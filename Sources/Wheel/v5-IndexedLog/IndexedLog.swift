enum IndexedLogError: Error {
    case missingRecord(offset: UInt64)
    case wrongID(expected: UInt32, actual: UInt32)
}

struct IndexedLog: Database {
    private let log: AppendOnlyLog
    private var offsets: [UInt32: UInt64]
    
    init(path: String) throws {
        let opened = try AppendOnlyLog(path: path)
        var rebuilt: [UInt32: UInt64] = [:]
        
        try opened.scan(requiringNewline: true) { offset, account in
            rebuilt[account.id] = offset
        }
        
        log = opened
        offsets = rebuilt
    }
    
    mutating func put(_ account: Account) throws {
        let offset = try log.append(account)
        offsets[account.id] = offset
    }
    
    func get(_ id: UInt32) throws -> Account? {
        guard let offset = offsets[id] else {
            return nil
        }
        
        guard let account = try log.readRecord(at: offset) else {
            throw IndexedLogError.missingRecord(offset: offset)
        }
        
        guard account.id == id else {
            throw IndexedLogError.wrongID(expected: id, actual: account.id)
        }
        
        return account
    }
    
    func ids() -> [UInt32] {
        Array(offsets.keys)
    }
}
