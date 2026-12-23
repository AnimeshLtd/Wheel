import Foundation

enum PagedIndexError: Error {
    case invalidFileSize(bytes: UInt64)
    case invalidPage(id: UInt64)
}

struct IndexPage {
    static let byteCount = 4_096
    static let capacity = (byteCount - Header.byteCount) / IndexEntry.byteCount

    struct Header {
        static let byteCount = 16
        private static let endOfChain = UInt64.max

        let entryCount: Int
        let lowerBoundary: UInt32
        let nextPageID: UInt64?

        init(entryCount: Int, lowerBoundary: UInt32, nextPageID: UInt64?) {
            self.entryCount = entryCount
            self.lowerBoundary = lowerBoundary
            self.nextPageID = nextPageID
        }

        init(bytes: Data) {
            (entryCount, lowerBoundary, nextPageID) = bytes.withUnsafeBytes { buffer in
                let count = UInt32(littleEndian: buffer.loadUnaligned(as: UInt32.self))
                let boundary = UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                let next = UInt64(littleEndian: buffer.loadUnaligned(fromByteOffset: 8, as: UInt64.self))
                return (Int(count), boundary, next == Self.endOfChain ? nil : next)
            }
        }

        func encode() -> Data {
            var bytes = Data()
            withUnsafeBytes(of: UInt32(entryCount).littleEndian) { bytes.append(contentsOf: $0) }
            withUnsafeBytes(of: lowerBoundary.littleEndian) { bytes.append(contentsOf: $0) }
            withUnsafeBytes(of: (nextPageID ?? Self.endOfChain).littleEndian) { bytes.append(contentsOf: $0) }
            return bytes
        }
    }

    let lowerBoundary: UInt32
    var nextPageID: UInt64?
    var entries: [IndexEntry]

    func lowerBound(_ id: UInt32) -> Int {
        var low = 0
        var high = entries.count
        while low < high {
            let middle = low + (high - low) / 2
            if entries[middle].id < id {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    func encode() -> Data {
        var bytes = Header(
            entryCount: entries.count,
            lowerBoundary: lowerBoundary,
            nextPageID: nextPageID
        ).encode()
        bytes.reserveCapacity(Self.byteCount)
        for entry in entries {
            bytes.append(entry.encode())
        }
        bytes.count = Self.byteCount
        return bytes
    }

    static func decode(_ bytes: Data, pageID: UInt64) throws -> Self {
        let header = Header(bytes: bytes)
        guard header.entryCount <= capacity else {
            throw PagedIndexError.invalidPage(id: pageID)
        }

        let entries = try (0..<header.entryCount).map { slot in
            let start = Header.byteCount + slot * IndexEntry.byteCount
            return try IndexEntry.decode(bytes[start..<(start + IndexEntry.byteCount)])
        }
        return Self(lowerBoundary: header.lowerBoundary, nextPageID: header.nextPageID, entries: entries)
    }
}
