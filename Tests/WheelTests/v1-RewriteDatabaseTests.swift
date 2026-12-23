import Foundation
import Testing
@testable import Wheel

@Test
func rewriteDatabasePersistsWholeFileRewrites() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.db")
    
    do {
        var database: any Database = try RewriteDatabase(path: url.path)
        
        #expect(try database.get(2) == nil)
        
        try database.put(Account(id: 1, balance: 999))
        try database.put(Account(id: 3, balance: -500))
        try database.put(Account(id: 1, balance: 1_000_000))
        try database.put(Account(id: 1, balance: 9))
        
        #expect(try database.get(2) == nil)
        #expect(try database.get(3) == Account(id: 3, balance: -500))
    }
    
    let reopened = try RewriteDatabase(path: url.path)
    #expect(try reopened.get(1) == Account(id: 1, balance: 9))
    
    let bytes = try Data(contentsOf: url)
    #expect(bytes == Data("1,9\n3,-500\n".utf8))
}
