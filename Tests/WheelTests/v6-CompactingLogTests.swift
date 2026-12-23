import Foundation
import Testing
@testable import Wheel

@Test
func compactingLogKeepsLatestRecordsAndContinuesWriting() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let url = directory.appendingPathComponent("accounts.log")
    
    do {
        var log = try CompactingLog(path: url.path)
        try log.put(Account(id: 2, balance: 123))
        
        for balance in Int64(0)..<100 {
            try log.put(Account(id: 1, balance: balance))
        }
        
        let before = try Data(contentsOf: url)
        try log.compact()
        let after = try Data(contentsOf: url)
        
        #expect(after.count < before.count)
        #expect(after == Data("1,99\n2,123\n".utf8))
        #expect(try log.get(1) == Account(id: 1, balance: 99))
        #expect(try log.get(2) == Account(id: 2, balance: 123))
        
        try log.put(Account(id: 1, balance: -7))
        #expect(try Data(contentsOf: url) == Data("1,99\n2,123\n1,-7\n".utf8))
    }
    
    let reopened = try CompactingLog(path: url.path)
    #expect(try reopened.get(1) == Account(id: 1, balance: -7))
    #expect(try reopened.get(2) == Account(id: 2, balance: 123))
    #expect(try reopened.get(3) == nil)
}
