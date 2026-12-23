import Foundation

enum RewriteDatabaseError: Error {
    case invalidUTF8
    case invalidRecord(line: Int)
}

/// Stores one account per line and rewrites the whole file on each put.
struct RewriteDatabase: Database {
    private let url: URL
    
    init(path: String) throws {
        // Open or create the file without truncating existing records.
        _ = try PositionalFile(path: path)
        url = URL(fileURLWithPath: path)
    }
    
    func put(_ account: Account) throws {
        var accounts = try readAccounts()
        
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }
        
        let text = accounts.map { "\($0.id),\($0.balance)\n" }.joined()
        try Data(text.utf8).write(to: url)
    }
    
    func get(_ id: UInt32) throws -> Account? {
        let accounts = try readAccounts()
        return accounts.first(where: { $0.id == id })
    }
    
    private func readAccounts() throws -> [Account] {
        let bytes = try Data(contentsOf: url)
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw RewriteDatabaseError.invalidUTF8
        }
        
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" {
            lines.removeLast()
        }
        
        return try lines.enumerated().map { index, rawLine in
            var line = rawLine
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
                throw RewriteDatabaseError.invalidRecord(line: index + 1)
            }
            
            return Account(id: id, balance: balance)
        }
    }
}
