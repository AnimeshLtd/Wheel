import Foundation

package func runBenchmark() throws {
    try withDemoDirectory { directory in
        print("store\tinsert\tupdate\tread\treopen\tbytes\tchecksum")
        
        try benchmarkStore(in: directory, name: "rewrite", open: RewriteDatabase.init(path:))
        try benchmarkStore(in: directory, name: "fixed", open: FixedLengthDatabase.init(path:))
        try benchmarkStore(in: directory, name: "directory", open: Directory.init(path:))
        try benchmarkStore(in: directory, name: "log", open: { path in
            try AppendOnlyLog(path: path)
        })
        try benchmarkStore(in: directory, name: "indexed", open: IndexedLog.init(path:))
        try benchmarkStore(in: directory, name: "compacting", open: CompactingLog.init(path:))
        
        let url = directory.appendingPathComponent("compacting")
        var log = try CompactingLog(path: url.path)
        let before = try demoFileSize(url)
        let (_, elapsed) = try measureDemo { try log.compact() }
        let after = try demoFileSize(url)
        print("compaction: \(elapsed), \(before) -> \(after) bytes")

        try benchmarkIndexWrites(in: directory)
        try benchmarkBPlusTreeLookups(in: directory)
    }
}

private enum BenchmarkError: Error {
    case unexpectedAccounts(store: String)
}

private struct BenchmarkRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

private func benchmarkIndexWrites(in directory: URL) throws {
    let lastID: UInt32 = 10_000
    let ids = UInt32(1)...lastID
    var random = BenchmarkRandom(state: 42)
    let inserts = ids.shuffled(using: &random).map { Account(id: $0, balance: Int64($0)) }
    let updatedAccounts = ids.map { Account(id: $0, balance: -Int64($0)) }
    let updates = updatedAccounts.shuffled(using: &random)

    let v7Log = directory.appendingPathComponent("v7.log").path
    let v7Index = directory.appendingPathComponent("v7.idx").path
    let v8Log = directory.appendingPathComponent("v8.log").path
    let v8Index = directory.appendingPathComponent("v8.idx").path

    print("\nIndex writes (\(lastID) operations per phase, shuffle seed 42)")
    print("phase\tstore\tindex bytes written\tbytes per op\tpage splits")

    do {
        let v7 = try SortedIndexedLog(logPath: v7Log, indexPath: v7Index)
        let v8 = try PagedIndexLog(logPath: v8Log, indexPath: v8Index)

        for (phase, accounts) in [("shuffled inserts", inserts), ("existing-key updates", updates)] {
            var v7Bytes: UInt64 = 0
            v8.resetIO()
            for account in accounts {
                v7Bytes += try v7.putMeasuringIO(account).indexBytesWritten
                try v8.put(account)
            }
            let v8Bytes = UInt64(v8.io.pageWrites) * UInt64(IndexPage.byteCount)
            let v7Average = String(format: "%.2f", Double(v7Bytes) / Double(accounts.count))
            let v8Average = String(format: "%.2f", Double(v8Bytes) / Double(accounts.count))
            print("\(phase)\tv7\t\(v7Bytes)\t\(v7Average)\t—")
            print("\(phase)\tv8\t\(v8Bytes)\t\(v8Average)\t\(v8.io.splits)")
        }
    }

    let v7 = try SortedIndexedLog(logPath: v7Log, indexPath: v7Index)
    let v8 = try PagedIndexLog(logPath: v8Log, indexPath: v8Index)
    guard try v7.range(0, UInt32.max) == updatedAccounts else {
        throw BenchmarkError.unexpectedAccounts(store: "v7")
    }
    guard try v8.range(0, UInt32.max) == updatedAccounts else {
        throw BenchmarkError.unexpectedAccounts(store: "v8")
    }
    print("Verified all \(lastID) updated accounts after reopening both stores.")
}

private func benchmarkBPlusTreeLookups(in directory: URL) throws {
    let pageSize = 64
    let store = try BPlusTreeIndexLog(
        logPath: directory.appendingPathComponent("v9.log").path,
        indexPath: directory.appendingPathComponent("v9.idx").path,
        pageSize: pageSize
    )
    var inserted: UInt32 = 0

    print("\nv9 point lookup (\(pageSize)-byte pages)")
    print("accounts\tlogical index page reads\trecords fetched from log")
    for count: UInt32 in [4, 16, 64, 256, 1_024] {
        for id in (inserted + 1)...count {
            try store.put(Account(id: id, balance: Int64(id)))
        }
        inserted = count
        store.resetIO()

        let id = count / 2
        guard try store.get(id) == Account(id: id, balance: Int64(id)) else {
            throw BenchmarkError.unexpectedAccounts(store: "v9")
        }
        print("\(count)\t\(store.indexPageReads)\t1")
    }
}

private func benchmarkStore<Engine: Database>(
    in directory: URL,
    name: String,
    open: (String) throws -> Engine
) throws {
    let initialAccounts: UInt32 = 1_000
    let operations: UInt32 = 2_000
    let url = directory.appendingPathComponent(name)
    
    func targetID(_ step: UInt32) -> UInt32 {
        1 + (step * 37) % initialAccounts
    }
    
    let insert: Duration
    let update: Duration
    let read: Duration
    let checksum: Int64
    
    do {
        var store = try open(url.path)
        
        (_, insert) = try measureDemo {
            for id in 1...initialAccounts {
                try store.put(Account(id: id, balance: Int64(id) * 100))
            }
        }
        
        (_, update) = try measureDemo {
            for step in 0..<operations {
                try store.put(Account(id: targetID(step), balance: Int64(step) * 1_000))
            }
        }
        
        (checksum, read) = try measureDemo {
            var sum: Int64 = 0
            for step in 0..<operations {
                if let account = try store.get(targetID(step)) {
                    sum += account.balance
                }
            }
            return sum
        }
    }
    
    let size = try demoFileSize(url)
    let (_, reopen) = try measureDemo { try open(url.path) }
    print("\(name)\t\(insert)\t\(update)\t\(read)\t\(reopen)\t\(size)\t\(checksum)")
}

func measureDemo<Value>(_ operation: () throws -> Value) rethrows -> (Value, Duration) {
    let clock = ContinuousClock()
    let start = clock.now
    let value = try operation()
    return (value, start.duration(to: clock.now))
}

func demoFileSize(_ url: URL) throws -> UInt64 {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let size = attributes[.size] as? NSNumber else {
        throw CocoaError(.fileReadUnknown)
    }
    return size.uint64Value
}

func withDemoDirectory(_ run: (URL) throws -> Void) throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent("wheel-\(UUID())")
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    try run(directory)
}
