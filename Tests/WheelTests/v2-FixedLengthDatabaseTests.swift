import Foundation
import Testing
@testable import Wheel

@Test
func fixedLengthDatabaseUsesDirectSlotsAndPersistsUpdates() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.db")
    
    do {
        var database: any Database = try FixedLengthDatabase(path: url.path)
        
        #expect(try database.get(1) == nil)
        
        try database.put(Account(id: 3, balance: -500))
        try database.put(Account(id: 1, balance: 999))
        try database.put(Account(id: 1, balance: 9))
        
        #expect(try database.get(2) == nil)
        #expect(try database.get(4) == nil)
        
        #expect(throws: FixedLengthDatabaseError.self) {
            try database.put(Account(id: 0, balance: 100))
        }
    }
    
    let reopened = try FixedLengthDatabase(path: url.path)
    #expect(try reopened.get(1) == Account(id: 1, balance: 9))
    #expect(try reopened.get(3) == Account(id: 3, balance: -500))
    
    let expectedBytes = Data([
        0x01, 0x00, 0x00, 0x00, // ID 1
        0x09, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // Balance 9
        
        0x00, 0x00, 0x00, 0x00, // Unwritten slot for ID 2
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        
        0x03, 0x00, 0x00, 0x00, // ID 3
        0x0C, 0xFE, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, // Balance -500
    ])
    
    #expect(try Data(contentsOf: url) == expectedBytes)
}
