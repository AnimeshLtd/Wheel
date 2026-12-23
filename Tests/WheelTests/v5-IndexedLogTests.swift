import Foundation
import Testing
@testable import Wheel

@Test
func indexedLogUpdatesItsIndexAndRebuildsItOnOpen() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.log")
    
    do {
        var log = try IndexedLog(path: url.path)
        
        try log.put(Account(id: 1, balance: 100))
        try log.put(Account(id: 3, balance: -500))
        try log.put(Account(id: 1, balance: 9))
        
        #expect(try log.get(1) == Account(id: 1, balance: 9))
        #expect(try log.get(2) == nil)
    }
    
    let reopened = try IndexedLog(path: url.path)
    #expect(try reopened.get(1) == Account(id: 1, balance: 9))
    #expect(try reopened.get(3) == Account(id: 3, balance: -500))
    #expect(try reopened.get(2) == nil)
    
    let expected = Data("1,100\n3,-500\n1,9\n".utf8)
    #expect(try Data(contentsOf: url) == expected)
}

@Test
func indexedLogRejectsAnUnterminatedRecordWhenRebuilding() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.log")
    try Data("1,100\n3,-500".utf8).write(to: url)
    
    #expect(throws: AppendOnlyLogError.self) {
        try IndexedLog(path: url.path)
    }
}
