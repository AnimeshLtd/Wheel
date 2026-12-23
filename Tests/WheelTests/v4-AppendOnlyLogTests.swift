import Foundation
import Testing
@testable import Wheel

@Test
func appendOnlyLogKeepsOldVersionsAndReturnsTheLatest() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.log")
    
    do {
        var database: any Database = try AppendOnlyLog(path: url.path)
        
        #expect(try database.get(1) == nil)
        
        try database.put(Account(id: 1, balance: 100))
        try database.put(Account(id: 3, balance: -500))
        try database.put(Account(id: 1, balance: 9))
    }
    
    let reopened = try AppendOnlyLog(path: url.path)
    #expect(try reopened.get(1) == Account(id: 1, balance: 9))
    #expect(try reopened.get(3) == Account(id: 3, balance: -500))
    #expect(try reopened.get(2) == nil)
    
    let expected = Data("1,100\n3,-500\n1,9\n".utf8)
    #expect(try Data(contentsOf: url) == expected)
}

@Test
func appendOnlyLogReadsARecordAcrossChunks() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.log")
    
    // 1,023 four-byte lines place the next record at byte 4,092.
    let prefix = String(repeating: "2,0\n", count: 1_023)
    try Data((prefix + "7,-12345\n8,42").utf8).write(to: url)
    
    let log = try AppendOnlyLog(path: url.path)
    #expect(try log.get(7) == Account(id: 7, balance: -12_345))
    #expect(try log.get(8) == Account(id: 8, balance: 42))
}
