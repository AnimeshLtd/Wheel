import Foundation

enum DatabaseRecordError: Error {
    case missingNewline(offset: UInt64)
    case malformedRecord(offset: UInt64)
    case wrongID(expected: UInt32, actual: UInt32)
}

enum DatabaseOpenError: Error {
    case samePath
    case missingPairedFile
    case inconsistentFileLengths
}

enum DatabaseWriteError: Error {
    case zeroID
}

struct PutIO: Equatable {
    let logBytesWritten: Int
    let indexBytesShifted: UInt64
    
    var indexBytesWritten: UInt64 {
        indexBytesShifted + UInt64(IndexEntry.byteCount)
    }
}

struct SortedIndexedLog: Database {
    /// Append-only log
    private let log: PositionalFile
    private let index: SortedIndex
    
    init(logPath: String, indexPath: String) throws {
        guard logPath != indexPath else {
            throw DatabaseOpenError.samePath
        }
        
        let files = FileManager.default
        let logExists = files.fileExists(atPath: logPath)
        let indexExists = files.fileExists(atPath: indexPath)
        
        guard logExists == indexExists else {
            throw DatabaseOpenError.missingPairedFile
        }
        
        let openedLog = try PositionalFile(path: logPath)
        let openedIndex = try SortedIndex(path: indexPath)
        
        let indexIsEmpty = try openedIndex.entryCount() == 0
        let logIsEmpty = try openedLog.sizeInBytes() == 0
        
        guard indexIsEmpty == logIsEmpty else {
            throw DatabaseOpenError.inconsistentFileLengths
        }
        
        log = openedLog
        index = openedIndex
    }
    
    func get(_ id: UInt32) throws -> Account? {
        let slot = try index.lowerBound(id)
        let count = try index.entryCount()
        
        guard slot < count else { return nil }
        
        let entry = try index.readEntry(slot: slot)
        guard entry.id == id else { return nil }
        
        return try readRecord(expectedID: id, at: entry.offset)
    }
    
    /// Returns accounts with IDs in [first, last], in ascending  order
    func range(_ first: UInt32, _ last: UInt32) throws -> [Account] {
        guard first <= last else { return [] }
        
        let count = try index.entryCount()
        var slot = try index.lowerBound(first)
        var accounts: [Account] = []
        
        while slot < count {
            let entry = try index.readEntry(slot: slot)
            if entry.id > last {
                break
            }
            
            let account = try readRecord(expectedID: entry.id, at: entry.offset)
            accounts.append(account)
            slot += 1
        }
        
        return accounts
    }
    
    func put(_ account: Account) throws {
        _ = try putMeasuringIO(account)
    }
    
    func putMeasuringIO(_ account: Account) throws -> PutIO {
        guard account.id != 0 else {
            throw DatabaseWriteError.zeroID
        }
        
        let count = try index.entryCount()
        let slot = try index.lowerBound(account.id)
        let alreadyExists = if slot < count {
            try index.readEntry(slot: slot).id == account.id
        } else {
            false
        }
        
        let offset = try log.sizeInBytes()
        let record = Data("\(account.id),\(account.balance)\n".utf8)
        try log.writeAll(record, at: offset)
        
        let shifted = if alreadyExists {
            UInt64(0)
        } else {
            try index.makeRoom(at: slot, count: count)
        }
        
        let entry = IndexEntry(id: account.id, offset: offset)
        try index.writeEntry(entry, at: slot)
        
        return PutIO(logBytesWritten: record.count, indexBytesShifted: shifted)
    }
    
    private func readRecord(expectedID: UInt32, at offset: UInt64) throws -> Account {
        let bytes = try readLine(at: offset)
        
        guard var line = String(data: bytes, encoding: .utf8) else {
            throw DatabaseRecordError.malformedRecord(offset: offset)
        }
        
        while line.last?.isWhitespace == true {
            line.removeLast()
        }
        
        let fields = line.split(
            separator: ",",
            maxSplits: 1,
            omittingEmptySubsequences: false
        )
        guard fields.count == 2,
              let id = UInt32(fields[0]),
              let balance = Int64(fields[1])
        else {
            throw DatabaseRecordError.malformedRecord(offset: offset)
        }
        
        guard id == expectedID else {
            throw DatabaseRecordError.wrongID(expected: expectedID, actual: id)
        }
        
        return Account(id: id, balance: balance)
    }
    
    private func readLine(at offset: UInt64) throws -> Data {
        let end = try log.sizeInBytes()
        var position = offset
        var line = Data()
        
        while position < end {
            let count = Int(min(end - position, 256))
            let chunk = try log.readExactly(count, at: position)
            
            if let newline = chunk.firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[..<newline])
                return line
            }
            
            line.append(chunk)
            position += UInt64(count)
        }
        
        throw DatabaseRecordError.missingNewline(offset: offset)
    }
}

