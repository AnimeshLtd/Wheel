import Foundation
import Testing
@testable import Wheel

@Test
func directoryDatabaseReusesAndRelocatesVariableLengthBalances() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.db")
    let headerSize = 49_152
    
    do {
        var database: any Database = try Directory(path: url.path)
        
        #expect(try database.get(1) == nil)
        #expect(try Data(contentsOf: url).count == headerSize)
        
        try database.put(Account(id: 1, balance: 1_234))
        #expect(try Data(contentsOf: url).count == headerSize + 4)
        
        try database.put(Account(id: 1, balance: 9))
        #expect(try database.get(1) == Account(id: 1, balance: 9))
        #expect(try Data(contentsOf: url).count == headerSize + 4)
        
        try database.put(Account(id: 1, balance: 22))
        #expect(try Data(contentsOf: url).count == headerSize + 6)
        
        #expect(throws: DirectoryError.self) {
            try database.get(4_097)
        }
    }
    
    let reopened = try Directory(path: url.path)
    #expect(try reopened.get(1) == Account(id: 1, balance: 22))
    #expect(try reopened.get(2) == nil)
    
    let bytes = try Data(contentsOf: url)
    #expect(Data(bytes.dropFirst(headerSize)) == Data("923422".utf8))
}
