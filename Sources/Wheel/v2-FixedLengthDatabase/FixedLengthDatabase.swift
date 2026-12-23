import Foundation

enum FixedLengthDatabaseError: Error {
    case zeroID
    case wrongID(expected: UInt32, actual: UInt32)
}

/// Stores each account in a 12-byte slot determined by its account ID.
struct FixedLengthDatabase: Database {
    private static let recordSize = 12
    private let file: PositionalFile
    
    init(path: String) throws {
        file = try PositionalFile(path: path)
    }
    
    func put(_ account: Account) throws {
        let position = try Self.offset(for: account.id)
        try file.writeAll(Self.encode(account), at: position)
    }
    
    func get(_ id: UInt32) throws -> Account? {
        let position = try Self.offset(for: id)
        let length = try file.sizeInBytes()
        guard position < length else { return nil }
        
        let bytes = try file.readExactly(Self.recordSize, at: position)
        let account = Self.decode(bytes)
        
        guard account.id != 0 else { return nil }
        guard account.id == id else {
            throw FixedLengthDatabaseError.wrongID(expected: id, actual: account.id)
        }
        
        return account
    }
    
    private static func offset(for id: UInt32) throws -> UInt64 {
        guard id != 0 else {
            throw FixedLengthDatabaseError.zeroID
        }
        
        let slot = UInt64(id) - 1
        return slot * UInt64(recordSize)
    }
    
    private static func encode(_ account: Account) -> Data {
        var bytes = Data()
        bytes.reserveCapacity(recordSize)
        
        withUnsafeBytes(of: account.id.littleEndian) { idBytes in
            bytes.append(contentsOf: idBytes)
        }
        withUnsafeBytes(of: account.balance.littleEndian) { balanceBytes in
            bytes.append(contentsOf: balanceBytes)
        }
        
        return bytes
    }
    
    private static func decode(_ bytes: Data) -> Account {
        bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            let id = buffer.loadUnaligned(as: UInt32.self)
            let balance = buffer.loadUnaligned(fromByteOffset: 4, as: Int64.self)
            return Account(
                id: UInt32(littleEndian: id),
                balance: Int64(littleEndian: balance)
            )
        }
    }
}
