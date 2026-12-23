import Foundation
import Testing
@testable import Wheel

@Test
func indexEntryUsesCorrectByteLayout() throws {
    let entry = IndexEntry(id: 0x0102_0304, offset: 0x0506_0708_090A_0B0C)
    let expectedBytes = Data([
        0x04, 0x03, 0x02, 0x01,
        0x0C, 0x0B, 0x0A, 0x09, 0x08, 0x07, 0x06, 0x05
    ])
    
    #expect(entry.encode() == expectedBytes)
    
    let decoded = try IndexEntry.decode(expectedBytes)
    #expect(decoded == entry)
}

@Test
func indexEntryRejectsAnIncompleteRecord() {
    let shortRecord = Data(repeating: 0, count: 11)
    
    #expect(throws: IndexCodecError.self) {
        try IndexEntry.decode(shortRecord)
    }
}
