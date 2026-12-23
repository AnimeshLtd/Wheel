import Foundation

enum DirectoryError: Error {
    case invalidID(UInt32)
    case incompleteDirectory
    case invalidRecordSpan
    case invalidBalance
}

private struct DirectoryEntry {
    static let byteCount = 12
    
    let offset: UInt64
    let length: UInt32
    
    var isEmpty: Bool {
        length == 0
    }
    
    func encode() -> Data {
        var bytes = Data()
        bytes.reserveCapacity(Self.byteCount)
        
        withUnsafeBytes(of: offset.littleEndian) { offsetBytes in
            bytes.append(contentsOf: offsetBytes)
        }
        withUnsafeBytes(of: length.littleEndian) { lengthBytes in
            bytes.append(contentsOf: lengthBytes)
        }
        
        return bytes
    }
    
    static func decode(_ bytes: Data) -> Self {
        bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            let offset = buffer.loadUnaligned(as: UInt64.self)
            let length = buffer.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
            return Self(
                offset: UInt64(littleEndian: offset),
                length: UInt32(littleEndian: length)
            )
        }
    }
}

struct Directory: Database {
    private static let slotCount: UInt32 = 4_096
    private static let headerSize = UInt64(slotCount) * UInt64(DirectoryEntry.byteCount)
    private static let maxBalanceBytes: UInt32 = 20
    
    private let file: PositionalFile
    
    init(path: String) throws {
        let opened = try PositionalFile(path: path)
        let size = try opened.sizeInBytes()
        
        if size == 0 {
            try opened.resize(to: Self.headerSize)
        } else if size < Self.headerSize {
            throw DirectoryError.incompleteDirectory
        }
        
        file = opened
    }
    
    func put(_ account: Account) throws {
        let slot = try Self.slotOffset(for: account.id)
        let existing = try readEntry(at: slot)
        let payload = Data(String(account.balance).utf8)
        let length = UInt32(payload.count)
        let fileSize = try file.sizeInBytes()
        
        let destination: UInt64
        if !existing.isEmpty && length <= existing.length {
            try Self.validateSpan(existing, fileSize: fileSize)
            destination = existing.offset
        } else {
            destination = fileSize
        }
        
        try file.writeAll(payload, at: destination)
        
        let updated = DirectoryEntry(offset: destination, length: length)
        try file.writeAll(updated.encode(), at: slot)
    }
    
    func get(_ id: UInt32) throws -> Account? {
        let slot = try Self.slotOffset(for: id)
        let entry = try readEntry(at: slot)
        guard !entry.isEmpty else { return nil }
        
        try Self.validateSpan(entry, fileSize: file.sizeInBytes())
        let bytes = try file.readExactly(Int(entry.length), at: entry.offset)
        
        guard let text = String(data: bytes, encoding: .utf8),
              let balance = Int64(text)
                else {
            throw DirectoryError.invalidBalance
        }
        
        return Account(id: id, balance: balance)
    }
    
    private static func slotOffset(for id: UInt32) throws -> UInt64 {
        guard id > 0 && id <= slotCount else {
            throw DirectoryError.invalidID(id)
        }
        return UInt64(id - 1) * UInt64(DirectoryEntry.byteCount)
    }
    
    private func readEntry(at slot: UInt64) throws -> DirectoryEntry {
        let bytes = try file.readExactly(DirectoryEntry.byteCount, at: slot)
        return DirectoryEntry.decode(bytes)
    }
    
    private static func validateSpan(_ entry: DirectoryEntry, fileSize: UInt64) throws {
        let (end, overflow) = entry.offset.addingReportingOverflow(UInt64(entry.length))
        
        guard !overflow,
              entry.offset >= headerSize,
              entry.length <= maxBalanceBytes,
              end <= fileSize
                else {
            throw DirectoryError.invalidRecordSpan
        }
    }
}
