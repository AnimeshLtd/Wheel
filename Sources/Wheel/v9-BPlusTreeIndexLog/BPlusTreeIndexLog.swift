import Foundation

/// A single-writer store for clean reopens.
final class BPlusTreeIndexLog: Database {
    private let log: AppendOnlyLog
    private let index: PositionalFile
    private var metadata: BPlusTreeMetadata

    private(set) var indexPageReads = 0
    private(set) var indexPageWrites = 0

    /// New indexes default to 4 KiB pages. Existing indexes use the stored size.
    init(logPath: String, indexPath: String, pageSize: Int? = nil) throws {
        guard logPath != indexPath else { throw DatabaseOpenError.samePath }
        if let pageSize { try BPlusTreeMetadata.validatePageSize(pageSize) }
        let files = FileManager.default
        guard files.fileExists(atPath: logPath) == files.fileExists(atPath: indexPath) else {
            throw DatabaseOpenError.missingPairedFile
        }

        log = try AppendOnlyLog(path: logPath)
        index = try PositionalFile(path: indexPath)
        let length = try index.sizeInBytes()
        if length == 0 {
            guard try log.sizeInBytes() == 0 else { throw DatabaseOpenError.inconsistentFileLengths }
            metadata = BPlusTreeMetadata(
                pageSize: pageSize ?? BPlusTreeMetadata.defaultPageSize,
                rootPageID: 1
            )
            try writeMetadata()
            try writePage(BPlusTreePage(kind: .leaf, entries: []), id: 1)
        } else {
            guard length >= BPlusTreeMetadata.byteCount else { throw BPlusTreeFormatError.invalidMetadata }
            let bytes = try index.readExactly(BPlusTreeMetadata.byteCount, at: 0)
            metadata = try BPlusTreeMetadata.decode(bytes)
            let storedSize = UInt64(metadata.pageSize)
            guard pageSize == nil || pageSize == metadata.pageSize,
                  length % storedSize == 0,
                  metadata.rootPageID > 0,
                  metadata.rootPageID < length / storedSize
            else {
                throw BPlusTreeFormatError.invalidMetadata
            }
            indexPageReads += 1
        }
    }

    func resetIO() {
        indexPageReads = 0
        indexPageWrites = 0
    }

    func get(_ id: UInt32) throws -> Account? {
        let page = try leaf(for: id)
        let slot = page.lowerBound(id)
        guard slot < page.entries.count, page.entries[slot].id == id else { return nil }
        return try readAccount(page.entries[slot])
    }

    func put(_ account: Account) throws {
        guard account.id != 0 else { throw DatabaseWriteError.zeroID }
        let offset = try log.append(account)
        let entry = IndexEntry(id: account.id, offset: offset)
        let oldRoot = metadata.rootPageID
        if let right = try insert(entry, into: oldRoot) {
            let left = IndexEntry(id: 0, offset: oldRoot)
            let newRoot = BPlusTreePage(kind: .branch, entries: [left, right])
            metadata.rootPageID = try appendPage(newRoot)
            try writeMetadata()
        }
    }

    /// Returns accounts in the inclusive range, ordered by ID.
    func range(_ first: UInt32, _ last: UInt32) throws -> [Account] {
        guard first <= last else { return [] }
        var page = try leaf(for: first)
        var slot = page.lowerBound(first)
        var accounts: [Account] = []

        while true {
            for entry in page.entries[slot...] {
                guard entry.id <= last else { return accounts }
                accounts.append(try readAccount(entry))
                if entry.id == last { return accounts }
            }
            guard let next = page.nextLeafID else { return accounts }
            page = try readPage(next)
            guard page.kind == .leaf else { throw BPlusTreeFormatError.invalidPage(next) }
            slot = 0
        }
    }

    private func leaf(for id: UInt32) throws -> BPlusTreePage {
        var pageID = metadata.rootPageID
        var page = try readPage(pageID)
        while page.kind == .branch {
            guard let slot = page.childSlot(for: id) else { throw BPlusTreeFormatError.invalidPage(pageID) }
            pageID = page.entries[slot].offset
            page = try readPage(pageID)
        }
        return page
    }

    /// Returns the lower fence and page ID of a new right sibling when a page splits.
    private func insert(_ entry: IndexEntry, into pageID: UInt64) throws -> IndexEntry? {
        var page = try readPage(pageID)
        switch page.kind {
        case .leaf:
            let slot = page.lowerBound(entry.id)
            if slot < page.entries.count, page.entries[slot].id == entry.id {
                page.entries[slot] = entry
            } else {
                page.entries.insert(entry, at: slot)
            }
        case .branch:
            guard let slot = page.childSlot(for: entry.id) else {
                throw BPlusTreeFormatError.invalidPage(pageID)
            }
            let childID = page.entries[slot].offset
            guard let right = try insert(entry, into: childID) else { return nil }
            page.entries.insert(right, at: slot + 1)
        }

        if page.entries.count <= BPlusTreePage.capacity(pageSize: metadata.pageSize) {
            try writePage(page, id: pageID)
            return nil
        }
        return try split(page, id: pageID)
    }

    private func split(_ page: BPlusTreePage, id: UInt64) throws -> IndexEntry {
        let middle = page.entries.count / 2
        let right = BPlusTreePage(
            kind: page.kind,
            nextLeafID: page.nextLeafID,
            entries: Array(page.entries[middle...])
        )
        let rightID = try appendPage(right)

        var left = page
        left.entries.removeSubrange(middle...)
        if left.kind == .leaf { left.nextLeafID = rightID }
        try writePage(left, id: id)
        return IndexEntry(id: page.entries[middle].id, offset: rightID)
    }

    private func readPage(_ pageID: UInt64) throws -> BPlusTreePage {
        let pageSize = UInt64(metadata.pageSize)
        let length = try index.sizeInBytes()
        guard pageID > 0, pageID < length / pageSize else {
            throw BPlusTreeFormatError.invalidPage(pageID)
        }
        let bytes = try index.readExactly(metadata.pageSize, at: pageID * pageSize)
        indexPageReads += 1
        return try BPlusTreePage.decode(bytes, pageID: pageID)
    }

    private func appendPage(_ page: BPlusTreePage) throws -> UInt64 {
        let length = try index.sizeInBytes()
        let pageSize = UInt64(metadata.pageSize)
        guard length % pageSize == 0 else { throw BPlusTreeFormatError.invalidMetadata }
        let pageID = length / pageSize
        try writePage(page, id: pageID)
        return pageID
    }

    private func writePage(_ page: BPlusTreePage, id: UInt64) throws {
        try index.writeAll(page.encode(pageSize: metadata.pageSize), at: id * UInt64(metadata.pageSize))
        indexPageWrites += 1
    }

    private func writeMetadata() throws {
        try index.writeAll(metadata.encode(), at: 0)
        indexPageWrites += 1
    }

    private func readAccount(_ entry: IndexEntry) throws -> Account {
        guard let account = try log.readRecord(at: entry.offset, requiringNewline: true) else {
            throw IndexedLogError.missingRecord(offset: entry.offset)
        }
        guard account.id == entry.id else {
            throw IndexedLogError.wrongID(expected: entry.id, actual: account.id)
        }
        return account
    }
}
