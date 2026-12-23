import Foundation
import Testing
@testable import Wheel

@Test("An empty index stores metadata and one leaf")
func emptyTree() throws {
    try withDemoDirectory { directory in
        let paths = TreePaths(directory)
        let store = try paths.open(pageSize: 64)
        #expect(store.indexPageWrites == 2)
        #expect(try store.get(1) == nil)
        #expect(try store.range(0, UInt32.max).isEmpty)
        #expect(throws: DatabaseWriteError.zeroID) {
            try store.put(Account(id: 0, balance: 0))
        }

        let file = try PositionalFile(path: paths.index)
        #expect(try file.sizeInBytes() == 128)
        #expect(try file.readExactly(24, at: 0) == Data("WHEELBPT".utf8) + Data([
            9, 0, 0, 0, 64, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0,
        ]))
        #expect(try file.readExactly(16, at: 64) == Data([
            1, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255,
        ]))
        let layout = try validateTree(paths.index, keys: [])
        #expect(layout.height == 1)
        #expect(try paths.open().indexPageReads == 1)
    }
}

@Test("The first split makes an internal root and links the two leaves")
func leafRootSplit() throws {
    try withDemoDirectory { directory in
        let paths = TreePaths(directory)
        let store = try paths.open(pageSize: 64)
        for id in UInt32(1)...4 {
            try store.put(Account(id: id, balance: Int64(id)))
        }
        store.resetIO()
        try store.put(Account(id: 5, balance: 5))
        #expect(store.indexPageReads == 1)
        #expect(store.indexPageWrites == 4)
        let layout = try validateTree(paths.index, keys: Array(1...5))
        #expect(layout.height == 2)
        #expect(layout.leafCount == 2)

        store.resetIO()
        try store.put(Account(id: 3, balance: -3))
        #expect(store.indexPageReads == 2)
        #expect(store.indexPageWrites == 1)
        #expect(try store.get(3) == Account(id: 3, balance: -3))

        var logged: [UInt32] = []
        try AppendOnlyLog(path: paths.log).scan(requiringNewline: true) { _, account in
            logged.append(account.id)
        }
        #expect(logged == [1, 2, 3, 4, 5, 3])
    }
}

@Test("An internal split can stop at the parent or propagate through the root")
func internalSplits() throws {
    try withDemoDirectory { directory in
        let paths = TreePaths(directory)
        let store = try paths.open(pageSize: 64)
        for id in UInt32(1)...14 {
            try store.put(Account(id: id, balance: Int64(id)))
        }
        let before = try validateTree(paths.index, keys: Array(1...14))
        #expect(before.height == 3)

        store.resetIO()
        try store.put(Account(id: 15, balance: 15))
        let after = try validateTree(paths.index, keys: Array(1...15))
        #expect(after.rootID == before.rootID)
        #expect(after.branchCount == before.branchCount + 1)
        #expect(store.indexPageWrites == 5)

        for id in UInt32(16)...22 {
            try store.put(Account(id: id, balance: Int64(id)))
        }
        store.resetIO()
        try store.put(Account(id: 23, balance: 23))
        #expect(store.indexPageWrites == 8)
        let taller = try validateTree(paths.index, keys: Array(1...23))
        #expect(taller.height == 4)
        #expect(taller.rootID != after.rootID)
    }
}

private enum InsertOrder: CaseIterable {
    case ascending, descending, shuffled

    func arrange(_ ids: [UInt32]) -> [UInt32] {
        switch self {
        case .ascending: return ids
        case .descending: return Array(ids.reversed())
        case .shuffled:
            var random = TreeTestRandom(state: 42)
            return ids.shuffled(using: &random)
        }
    }
}

@Test("Ordered and shuffled inserts survive reopen and support inclusive ranges",
      arguments: InsertOrder.allCases)
private func insertsAndRanges(order: InsertOrder) throws {
    try withDemoDirectory { directory in
        let paths = TreePaths(directory)
        let ids = (UInt32(1)...96).map { $0 * 2 }
        do {
            let store = try paths.open(pageSize: 64)
            for id in order.arrange(ids) {
                try store.put(Account(id: id, balance: Int64(id)))
            }
        }

        let reopened = try paths.open()
        #expect(reopened.indexPageReads == 1)
        #expect(reopened.indexPageWrites == 0)
        for id in ids {
            #expect(try reopened.get(id) == Account(id: id, balance: Int64(id)))
        }
        #expect(try reopened.get(0) == nil)
        #expect(try reopened.get(41) == nil)
        #expect(try reopened.range(41, 62).map(\.id) == ids.filter { (41...62).contains($0) })
        #expect(try reopened.range(0, 1).isEmpty)
        #expect(try reopened.range(193, 500).isEmpty)
        #expect(try reopened.range(62, 41).isEmpty)

        let newIDs: [UInt32] = [1, 41, UInt32.max]
        for id in newIDs {
            try reopened.put(Account(id: id, balance: Int64.max))
        }
        try reopened.put(Account(id: 42, balance: Int64.min))
        let expectedIDs = (ids + newIDs).sorted()
        _ = try validateTree(paths.index, keys: expectedIDs)

        let final = try paths.open()
        let expected = expectedIDs.map { id in
            let balance: Int64
            if id == 42 {
                balance = .min
            } else if newIDs.contains(id) {
                balance = .max
            } else {
                balance = Int64(id)
            }
            return Account(id: id, balance: balance)
        }
        #expect(try final.range(0, UInt32.max) == expected)
    }
}

@Test("Mixed writes and reads agree with a dictionary")
func dictionaryModel() throws {
    try withDemoDirectory { directory in
        let paths = TreePaths(directory)
        var store = try paths.open(pageSize: 64)
        var random = TreeTestRandom(state: 37)
        var model: [UInt32: Int64] = [:]

        for step in 0..<600 {
            let id = UInt32.random(in: 1...150, using: &random)
            if step.isMultiple(of: 5) {
                let expected = model[id].map { Account(id: id, balance: $0) }
                #expect(try store.get(id) == expected)
            } else {
                let balance = Int64(step) - 300
                try store.put(Account(id: id, balance: balance))
                model[id] = balance
            }

            if step.isMultiple(of: 50) {
                let last = id + 21
                let expected = model.filter { (id...last).contains($0.key) }
                    .map { Account(id: $0.key, balance: $0.value) }
                    .sorted { $0.id < $1.id }
                #expect(try store.range(id, last) == expected)
                _ = try validateTree(paths.index, keys: model.keys.sorted())
                store = try paths.open()
            }
        }

        let keys = model.keys.sorted()
        let expected = model.map { Account(id: $0.key, balance: $0.value) }.sorted { $0.id < $1.id }
        #expect(try store.range(0, UInt32.max) == expected)
        _ = try validateTree(paths.index, keys: keys)
    }
}

@Test("Opening rejects an incompatible page size and a truncated index")
func invalidMetadata() throws {
    try withDemoDirectory { directory in
        let paths = TreePaths(directory)
        _ = try paths.open(pageSize: 64)
        #expect(throws: BPlusTreeFormatError.self) {
            try paths.open(pageSize: 128)
        }
        let index = try PositionalFile(path: paths.index)
        try index.resize(to: 127)
        #expect(throws: BPlusTreeFormatError.self) {
            try paths.open()
        }
    }
}

private struct TreePaths {
    let log: String
    let index: String

    init(_ directory: URL) {
        log = directory.appendingPathComponent("accounts.log").path
        index = directory.appendingPathComponent("accounts.idx").path
    }

    func open(pageSize: Int? = nil) throws -> BPlusTreeIndexLog {
        try BPlusTreeIndexLog(logPath: log, indexPath: index, pageSize: pageSize)
    }
}

private struct TreeTestRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

private struct TreeLayout {
    let rootID: UInt64
    let height: Int
    let leafCount: Int
    let branchCount: Int
}

/// Walk the tree from disk independently of the engine's search and range implementations.
private func validateTree(_ path: String, keys: [UInt32]) throws -> TreeLayout {
    let file = try PositionalFile(path: path)
    let metadata = try BPlusTreeMetadata.decode(file.readExactly(BPlusTreeMetadata.byteCount, at: 0))
    let size = UInt64(metadata.pageSize)
    let length = try file.sizeInBytes()
    try #require(length % size == 0)
    let pageCount = length / size
    var visited: Set<UInt64> = []
    var leaves: [(id: UInt64, next: UInt64?)] = []
    var leafKeys: [UInt32] = []
    var leafDepths: Set<Int> = []

    func visit(_ id: UInt64, lower: UInt32, upper: UInt32?, depth: Int) throws {
        try #require(id > 0 && id < pageCount)
        let isNew = visited.insert(id).inserted
        try #require(isNew, "A page was reached twice")
        let bytes = try file.readExactly(metadata.pageSize, at: id * size)
        let page = try BPlusTreePage.decode(bytes, pageID: id)
        let ids = page.entries.map(\.id)
        #expect(ids.count <= BPlusTreePage.capacity(pageSize: metadata.pageSize))
        #expect(zip(ids, ids.dropFirst()).allSatisfy { $0.0 < $0.1 })
        #expect(ids.allSatisfy { key in key >= lower && (upper.map { key < $0 } ?? true) })

        switch page.kind {
        case .leaf:
            if id != metadata.rootPageID { #expect(!ids.isEmpty) }
            if lower != 0 { #expect(ids.first == lower) }
            #expect(!ids.contains(0))
            leaves.append((id, page.nextLeafID))
            leafKeys.append(contentsOf: ids)
            leafDepths.insert(depth)
        case .branch:
            #expect(ids.first == lower)
            #expect(page.nextLeafID == nil)
            for slot in page.entries.indices {
                let child = page.entries[slot]
                let nextFence = slot + 1 < ids.count ? ids[slot + 1] : upper
                try visit(child.offset, lower: child.id, upper: nextFence, depth: depth + 1)
            }
        }
    }

    try visit(metadata.rootPageID, lower: 0, upper: nil, depth: 1)
    #expect(UInt64(visited.count) == pageCount - 1)
    #expect(leafDepths.count == 1)
    #expect(Set(leafKeys).count == leafKeys.count)
    #expect(leafKeys == keys)
    for slot in leaves.indices {
        let successor = slot + 1 < leaves.count ? leaves[slot + 1].id : nil
        #expect(leaves[slot].next == successor)
    }
    return TreeLayout(
        rootID: metadata.rootPageID,
        height: try #require(leafDepths.first),
        leafCount: leaves.count,
        branchCount: visited.count - leaves.count
    )
}
