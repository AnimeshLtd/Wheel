import Darwin
import Foundation

enum CompactionError: Error {
    case missingAccount(UInt32)
}

struct CompactingLog: Database {
    private let path: String
    private var inner: IndexedLog
    
    init(path: String) throws {
        self.path = path
        inner = try IndexedLog(path: path)
    }
    
    mutating func put(_ account: Account) throws {
        try inner.put(account)
    }
    
    func get(_ id: UInt32) throws -> Account? {
        try inner.get(id)
    }
    
    mutating func compact() throws {
        let temporaryPath = path + ".compact"
        let output = try AppendOnlyLog(path: temporaryPath, createExclusively: true)
        
        var installed = false
        defer {
            if !installed {
                try? FileManager.default.removeItem(atPath: temporaryPath)
            }
        }
        
        for id in inner.ids().sorted() {
            guard let account = try inner.get(id) else {
                throw CompactionError.missingAccount(id)
            }
            try output.put(account)
        }
        
        let replacement = try IndexedLog(path: temporaryPath)
        
        let result = temporaryPath.withCString { source in
            path.withCString { destination in
                Darwin.rename(source, destination)
            }
        }
        guard result == 0 else {
            throw FileIOError.systemCall(operation: "rename", code: errno)
        }
        
        installed = true
        inner = replacement
    }
}
