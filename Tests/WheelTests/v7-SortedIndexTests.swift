import Foundation
import Testing
@testable import Wheel

@Test
func sortedIndexReadsSlotsAndFindsInsertionPoints() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: false
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    
    let path = directory.appendingPathComponent("accounts.idx").path
    let entries = [
        IndexEntry(id: 10, offset: 0),
        IndexEntry(id: 20, offset: 37),
        IndexEntry(id: 40, offset: 81),
    ]
    
    do {
        let file = try PositionalFile(path: path)
        for (slot, entry) in entries.enumerated() {
            let byteOffset = UInt64(slot) * UInt64(IndexEntry.byteCount)
            try file.writeAll(entry.encode(), at: byteOffset)
        }
    }
    
    let index = try SortedIndex(path: path)
    
    #expect(try index.entryCount() == 3)
    #expect(try index.readEntry(slot: 2) == entries[2])
    
    #expect(try index.lowerBound(5) == 0)    // Before the first key
    #expect(try index.lowerBound(20) == 1)   // Exact match
    #expect(try index.lowerBound(30) == 2)   // Between keys
    #expect(try index.lowerBound(41) == 3)   // After the last key
    
    #expect(throws: SortedIndexError.self) {
        try index.readEntry(slot: UInt64.max)
    }
}
