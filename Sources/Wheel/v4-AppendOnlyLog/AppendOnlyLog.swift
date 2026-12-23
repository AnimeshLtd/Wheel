import Foundation

enum AppendOnlyLogError: Error {
    case invalidRecord(offset: UInt64)
    case missingNewline(offset: UInt64)
}

struct AppendOnlyLog: Database {
    private let file: PositionalFile
    
    init(path: String, createExclusively: Bool = false) throws {
        file = try PositionalFile(path: path, createExclusively: createExclusively)
    }
    
    func put(_ account: Account) throws {
        _ = try append(account)
    }
    
    func get(_ id: UInt32) throws -> Account? {
        var latest: Account?
        
        try scan { _, account in
            if account.id == id {
                latest = account
            }
        }
        
        return latest
    }
    
    /// Appends a record and returns its starting byte offset
    func append(_ account: Account) throws -> UInt64 {
        let offset = try file.sizeInBytes()
        let bytes = Data("\(account.id),\(account.balance)\n".utf8)
        try file.writeAll(bytes, at: offset)
        return offset
    }
    
    /// Visits records in file order with the starting byte offset of each
    func scan(
        requiringNewline: Bool = false,
        _ visit: (UInt64, Account) throws -> Void
    ) throws {
        try scanRecords(from: 0, requiringNewline: requiringNewline) { offset, account in
            try visit(offset, account)
            return true
        }
    }
    
    /// Reads the first record starting at the given byte offset
    func readRecord(at offset: UInt64, requiringNewline: Bool = false) throws -> Account? {
        var result: Account?
        
        try scanRecords(from: offset, requiringNewline: requiringNewline) { _, account in
            result = account
            return false
        }
        
        return result
    }

    func sizeInBytes() throws -> UInt64 {
        try file.sizeInBytes()
    }
    
    /// The visitor returns true to continue or false to stop
    private func scanRecords(
        from offset: UInt64,
        requiringNewline: Bool,
        _ visit: (UInt64, Account) throws -> Bool
    ) throws {
        let end = try file.sizeInBytes()
        var position = offset
        var lineStart = offset
        var line = Data()
        
        while position < end {
            let count = Int(min(end - position, 4_096))
            let chunk = try file.readExactly(count, at: position)
            
            for (index, byte) in chunk.enumerated() {
                if byte == 0x0A {
                    let account = try Self.decode(line, at: lineStart)
                    guard try visit(lineStart, account) else { return }
                    
                    line.removeAll(keepingCapacity: true)
                    lineStart = position + UInt64(index) + 1
                } else {
                    line.append(byte)
                }
            }
            
            position += UInt64(count)
        }
        
        if !line.isEmpty {
            guard !requiringNewline else {
                throw AppendOnlyLogError.missingNewline(offset: lineStart)
            }
            
            let account = try Self.decode(line, at: lineStart)
            _ = try visit(lineStart, account)
        }
    }
    
    private static func decode(_ bytes: Data, at offset: UInt64) throws -> Account {
        guard var text = String(data: bytes, encoding: .utf8) else {
            throw AppendOnlyLogError.invalidRecord(offset: offset)
        }
        
        while text.last?.isWhitespace == true {
            text.removeLast()
        }
        
        let fields = text.split(
            separator: ",",
            maxSplits: 1,
            omittingEmptySubsequences: false
        )
        guard fields.count == 2,
              let id = UInt32(fields[0]),
              let balance = Int64(fields[1])
                else {
            throw AppendOnlyLogError.invalidRecord(offset: offset)
        }
        
        return Account(id: id, balance: balance)
    }
}
