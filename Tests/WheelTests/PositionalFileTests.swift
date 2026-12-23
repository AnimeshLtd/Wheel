import Foundation
import Testing
@testable import Wheel

@Test
func positionalFileReadsSecondEntryAfterReopening() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let path = directory.appendingPathComponent("accounts.idx").path
    let first = IndexEntry(id: 10, offset: 0)
    let second = IndexEntry(id: 20, offset: 37)
    let entrySize = IndexEntry.byteCount
    let secondSlotOffset = UInt64(entrySize)
    
    do {
        let file = try PositionalFile(path: path)
        try file.writeAll(first.encode(), at: 0)
        try file.writeAll(second.encode(), at: secondSlotOffset)
    }
    
    let reopened = try PositionalFile(path: path)
    let secondBytes = try reopened.readExactly(entrySize, at: secondSlotOffset)
    let firstBytes = try reopened.readExactly(entrySize, at: 0)
    
    let decodedSecond = try IndexEntry.decode(secondBytes)
    let decodedFirst = try IndexEntry.decode(firstBytes)
    
    #expect(decodedSecond == second)
    #expect(decodedFirst == first)
    
    #expect(throws: FileIOError.self) {
        try reopened.readExactly(entrySize, at: secondSlotOffset + 1)
    }
}
