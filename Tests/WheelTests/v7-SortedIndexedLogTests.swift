import Foundation
import Testing
@testable import Wheel

@Test
func SortedIndexedLogGetsTheRecordAtTheIndexedOffset() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let logPath = directory.appendingPathComponent("accounts.log").path
    let indexPath = directory.appendingPathComponent("accounts.idx").path
    
    do {
        let log = try PositionalFile(path: logPath)
        let index = try PositionalFile(path: indexPath)
        
        try log.writeAll(Data("10,100\n40,7\n10,-25\n".utf8), at: 0)
        
        // The log is in append order. The index is in ID order.
        try index.writeAll(IndexEntry(id: 10, offset: 12).encode(), at: 0)
        try index.writeAll(IndexEntry(id: 40, offset: 7).encode(), at: 12)
        
        // This entry points to a complete line for the wrong account.
        try index.writeAll(IndexEntry(id: 50, offset: 7).encode(), at: 24)
    }
    
    let store = try SortedIndexedLog(logPath: logPath, indexPath: indexPath)
    
    #expect(try store.get(10) == Account(id: 10, balance: -25))
    #expect(try store.get(40) == Account(id: 40, balance: 7))
    #expect(try store.get(20) == nil)
    #expect(try store.get(99) == nil)
    
    #expect(throws: DatabaseRecordError.self) {
        try store.get(50)
    }
}

@Test
func SortedIndexedLogInsertsAndUpdatesAcrossReopen() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let logPath = directory.appendingPathComponent("accounts.log").path
    let indexPath = directory.appendingPathComponent("accounts.idx").path
    
    do {
        let store = try SortedIndexedLog(logPath: logPath, indexPath: indexPath)
        try store.put(Account(id: 30, balance: 300))
        try store.put(Account(id: 40, balance: 400))
        try store.put(Account(id: 10, balance: 100))
        try store.put(Account(id: 20, balance: 200))
        try store.put(Account(id: 30, balance: -5))
        
        #expect(throws: DatabaseWriteError.self) {
            try store.put(Account(id: 0, balance: 0))
        }
    }
    
    let reopened = try SortedIndexedLog(logPath: logPath, indexPath: indexPath)
    #expect(try reopened.get(10) == Account(id: 10, balance: 100))
    #expect(try reopened.get(20) == Account(id: 20, balance: 200))
    #expect(try reopened.get(30) == Account(id: 30, balance: -5))
    #expect(try reopened.get(40) == Account(id: 40, balance: 400))
    
    let index = try SortedIndex(path: indexPath)
    #expect(try index.entryCount() == 4)
    
    let sortedIDs = try (0..<UInt64(4)).map { slot in
        try index.readEntry(slot: slot).id
    }
    #expect(sortedIDs == [10, 20, 30, 40])
}

@Test
func SortedIndexedLogShiftsAcrossMultipleChunks() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let logPath = directory.appendingPathComponent("accounts.log").path
    let indexPath = directory.appendingPathComponent("accounts.idx").path
    
    do {
        let store = try SortedIndexedLog(logPath: logPath, indexPath: indexPath)
        
        for id in UInt32(2)...UInt32(2_049) {
            try store.put(Account(id: id, balance: Int64(id)))
        }
        
        let endInsert = try store.putMeasuringIO(Account(id: 2_050, balance: 2_050))
        #expect(endInsert.logBytesWritten == 10)
        #expect(endInsert.indexBytesShifted == 0)
        #expect(endInsert.indexBytesWritten == 12)
        
        // Change the balance, then restore it so the range fixture stays the same.
        let update = try store.putMeasuringIO(Account(id: 1_000, balance: -1))
        #expect(update.logBytesWritten == 8)
        #expect(update.indexBytesShifted == 0)
        #expect(update.indexBytesWritten == 12)
        try store.put(Account(id: 1_000, balance: 1_000))
        
        let frontInsert = try store.putMeasuringIO(Account(id: 1, balance: -1))
        #expect(frontInsert.logBytesWritten == 5)
        #expect(frontInsert.indexBytesShifted == 24_588)
        #expect(frontInsert.indexBytesWritten == 24_600)
    }
    
    let reopened = try SortedIndexedLog(logPath: logPath, indexPath: indexPath)
    
    let expected = (UInt32(1)...UInt32(2_050)).map { id in
        Account(id: id, balance: id == 1 ? -1 : Int64(id))
    }
    
    #expect(try reopened.range(0, UInt32.max) == expected)
    #expect(try reopened.range(2_049, 2_050) == Array(expected.suffix(2)))
    #expect(try reopened.range(0, 1) == [Account(id: 1, balance: -1)])
    #expect(try reopened.range(2_051, UInt32.max).isEmpty)
    #expect(try reopened.range(10, 9).isEmpty)
}

@Test
func SortedIndexedLogRejectsAMissingIndexWithoutCreatingIt() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let logPath = directory.appendingPathComponent("accounts.log").path
    let indexPath = directory.appendingPathComponent("accounts.idx").path
    
    try Data("10,100\n".utf8).write(to: URL(fileURLWithPath: logPath))
    
    #expect(throws: DatabaseOpenError.self) {
        try SortedIndexedLog(logPath: logPath, indexPath: indexPath)
    }
    #expect(!FileManager.default.fileExists(atPath: indexPath))
}
