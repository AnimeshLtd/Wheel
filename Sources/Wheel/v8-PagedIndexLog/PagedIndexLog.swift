import Foundation

struct IndexPageIO: Equatable {
    fileprivate(set) var pageReads = 0
    fileprivate(set) var pageWrites = 0
    fileprivate(set) var splits = 0
}

/// A single-writer store with separate log and index files and clean reopen
final class PagedIndexLog: Database {
    private struct PageRoute {
        let lowerBoundary: UInt32
        let pageID: UInt64
    }

    private let log: AppendOnlyLog
    private let index: PositionalFile
    private var directory: [PageRoute]

    private(set) var io = IndexPageIO()
    var pageCount: Int { directory.count }

    init(logPath: String, indexPath: String) throws {
        guard logPath != indexPath else { throw DatabaseOpenError.samePath }

        let files = FileManager.default
        let logExists = files.fileExists(atPath: logPath)
        let indexExists = files.fileExists(atPath: indexPath)
        guard logExists == indexExists else { throw DatabaseOpenError.missingPairedFile }
        let openedLog = try AppendOnlyLog(path: logPath)
        let openedIndex = try PositionalFile(path: indexPath)
        let indexSize = try openedIndex.sizeInBytes()
        let pageSize = UInt64(IndexPage.byteCount)
        guard indexSize % pageSize == 0 else {
            throw PagedIndexError.invalidFileSize(bytes: indexSize)
        }

        if indexSize == 0 {
            guard try openedLog.sizeInBytes() == 0 else {
                throw DatabaseOpenError.inconsistentFileLengths
            }
            let firstPage = IndexPage(lowerBoundary: 0, nextPageID: nil, entries: [])
            try openedIndex.writeAll(firstPage.encode(), at: 0)
            directory = [PageRoute(lowerBoundary: 0, pageID: 0)]
        } else {
            directory = try Self.rebuildDirectory(from: openedIndex, pageCount: indexSize / pageSize)
        }
        log = openedLog
        index = openedIndex
    }

    func resetIO() {
        io = IndexPageIO()
    }

    func get(_ id: UInt32) throws -> Account? {
        let page = try readPage(directory[route(id)].pageID)
        let slot = page.lowerBound(id)
        guard slot < page.entries.count, page.entries[slot].id == id else { return nil }
        return try readAccount(page.entries[slot])
    }

    func put(_ account: Account) throws {
        guard account.id != 0 else { throw DatabaseWriteError.zeroID }

        let routeSlot = route(account.id)
        let pageID = directory[routeSlot].pageID
        var page = try readPage(pageID)
        let slot = page.lowerBound(account.id)

        let offset = try log.append(account)
        let entry = IndexEntry(id: account.id, offset: offset)
        if slot < page.entries.count, page.entries[slot].id == account.id {
            page.entries[slot] = entry
        } else {
            page.entries.insert(entry, at: slot)
        }

        if page.entries.count <= IndexPage.capacity {
            try writePage(page, id: pageID)
        } else {
            try split(page, at: routeSlot)
        }
    }

    /// Returns accounts in the inclusive range, ordered by ID.
    func range(_ first: UInt32, _ last: UInt32) throws -> [Account] {
        guard first <= last else { return [] }

        var page = try readPage(directory[route(first)].pageID)
        var entrySlot = page.lowerBound(first)
        var accounts: [Account] = []

        while true {
            for entry in page.entries[entrySlot...] {
                guard entry.id <= last else { return accounts }
                accounts.append(try readAccount(entry))
                if entry.id == last { return accounts }
            }

            guard let nextPageID = page.nextPageID else { return accounts }
            page = try readPage(nextPageID)
            entrySlot = 0
        }
    }

    private static func rebuildDirectory(
        from index: PositionalFile,
        pageCount: UInt64
    ) throws -> [PageRoute] {
        var routes: [PageRoute] = []
        var nextPageID: UInt64? = 0
        while let pageID = nextPageID {
            guard pageID < pageCount, UInt64(routes.count) < pageCount else {
                throw PagedIndexError.invalidPage(id: pageID)
            }
            let bytes = try index.readExactly(IndexPage.Header.byteCount, at: pageOffset(pageID))
            let header = IndexPage.Header(bytes: bytes)
            let validBoundary = routes.last.map { $0.lowerBoundary < header.lowerBoundary }
                ?? (header.lowerBoundary == 0)
            guard validBoundary else {
                throw PagedIndexError.invalidPage(id: pageID)
            }
            routes.append(PageRoute(lowerBoundary: header.lowerBoundary, pageID: pageID))
            nextPageID = header.nextPageID
        }
        guard UInt64(routes.count) == pageCount else {
            throw DatabaseOpenError.inconsistentFileLengths
        }
        return routes
    }

    /// The first page starts at boundary zero, below every valid account ID.
    private func route(_ id: UInt32) -> Int {
        var low = 0
        var high = directory.count
        while low < high {
            let middle = low + (high - low) / 2
            if directory[middle].lowerBoundary <= id {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low - 1
    }

    private func readPage(_ pageID: UInt64) throws -> IndexPage {
        let bytes = try index.readExactly(IndexPage.byteCount, at: Self.pageOffset(pageID))
        io.pageReads += 1
        return try IndexPage.decode(bytes, pageID: pageID)
    }

    private func split(_ page: IndexPage, at slot: Int) throws {
        let middle = page.entries.count / 2
        let rightID = UInt64(directory.count)
        let boundary = page.entries[middle].id
        let right = IndexPage(
            lowerBoundary: boundary,
            nextPageID: page.nextPageID,
            entries: Array(page.entries[middle...])
        )
        var left = page
        left.entries.removeSubrange(middle...)
        left.nextPageID = rightID

        try writePage(right, id: rightID)
        try writePage(left, id: directory[slot].pageID)
        directory.insert(PageRoute(lowerBoundary: boundary, pageID: rightID), at: slot + 1)
        io.splits += 1
    }

    private func writePage(_ page: IndexPage, id: UInt64) throws {
        try index.writeAll(page.encode(), at: Self.pageOffset(id))
        io.pageWrites += 1
    }

    private static func pageOffset(_ pageID: UInt64) -> UInt64 {
        pageID * UInt64(IndexPage.byteCount)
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
