import Foundation

enum BPlusTreeFormatError: Error {
    case invalidPageSize(Int)
    case invalidMetadata
    case invalidPage(UInt64)
}

struct BPlusTreeMetadata {
    static let defaultPageSize = 4_096
    static let byteCount = 24
    private static let magic = Data("WHEELBPT".utf8)
    private static let version: UInt32 = 9

    let pageSize: Int
    var rootPageID: UInt64

    static func validatePageSize(_ size: Int) throws {
        guard size >= 64, UInt32(exactly: size) != nil else {
            throw BPlusTreeFormatError.invalidPageSize(size)
        }
    }

    func encode() -> Data {
        var bytes = Self.magic
        withUnsafeBytes(of: Self.version.littleEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(pageSize).littleEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: rootPageID.littleEndian) { bytes.append(contentsOf: $0) }
        bytes.count = pageSize
        return bytes
    }

    static func decode(_ bytes: Data) throws -> Self {
        guard bytes.count >= byteCount, bytes.prefix(magic.count) == magic else {
            throw BPlusTreeFormatError.invalidMetadata
        }
        let (version, pageSize, rootPageID) = bytes.withUnsafeBytes { buffer in
            (
                UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 8, as: UInt32.self)),
                UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 12, as: UInt32.self)),
                UInt64(littleEndian: buffer.loadUnaligned(fromByteOffset: 16, as: UInt64.self))
            )
        }
        guard version == Self.version else { throw BPlusTreeFormatError.invalidMetadata }
        try validatePageSize(Int(pageSize))
        return Self(pageSize: Int(pageSize), rootPageID: rootPageID)
    }
}

struct BPlusTreePage {
    enum Kind: UInt8 {
        case leaf = 1
        case branch = 2
    }

    static let headerSize = 16
    private static let noNextLeaf = UInt64.max

    let kind: Kind
    var nextLeafID: UInt64? = nil
    // IndexEntry.offset is a log offset in leaves and a child page ID in branches.
    var entries: [IndexEntry]

    static func capacity(pageSize: Int) -> Int {
        (pageSize - headerSize) / IndexEntry.byteCount
    }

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

    func childSlot(for id: UInt32) -> Int? {
        let slot = lowerBound(id)
        if slot < entries.count, entries[slot].id == id { return slot }
        return slot > 0 ? slot - 1 : nil
    }

    func encode(pageSize: Int) -> Data {
        var bytes = Data([kind.rawValue, 0, 0, 0])
        bytes.reserveCapacity(pageSize)
        withUnsafeBytes(of: UInt32(entries.count).littleEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: (nextLeafID ?? Self.noNextLeaf).littleEndian) { bytes.append(contentsOf: $0) }
        for entry in entries {
            bytes.append(entry.encode())
        }
        bytes.count = pageSize
        return bytes
    }

    static func decode(_ bytes: Data, pageID: UInt64) throws -> Self {
        guard bytes.count >= headerSize, let kind = Kind(rawValue: bytes[bytes.startIndex]) else {
            throw BPlusTreeFormatError.invalidPage(pageID)
        }
        let (count, next) = bytes.withUnsafeBytes { buffer in
            (
                UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 4, as: UInt32.self)),
                UInt64(littleEndian: buffer.loadUnaligned(fromByteOffset: 8, as: UInt64.self))
            )
        }
        guard count <= capacity(pageSize: bytes.count),
              kind == .leaf || (count > 0 && next == noNextLeaf)
        else {
            throw BPlusTreeFormatError.invalidPage(pageID)
        }
        let entries = try (0..<Int(count)).map { slot in
            let start = bytes.startIndex + headerSize + slot * IndexEntry.byteCount
            return try IndexEntry.decode(bytes[start..<(start + IndexEntry.byteCount)])
        }
        return Self(kind: kind, nextLeafID: next == noNextLeaf ? nil : next, entries: entries)
    }
}
