enum SortedIndexError: Error {
    case invalidFileSize(bytes: UInt64)
    case slotOffsetOverflow(slot: UInt64)
}

struct SortedIndex {
    private let file: PositionalFile
    
    init(path: String) throws {
        file = try PositionalFile(path: path)
    }
    
    func entryCount() throws -> UInt64 {
        let size = try file.sizeInBytes()
        let width = UInt64(IndexEntry.byteCount)
        
        guard size % width == 0 else {
            throw SortedIndexError.invalidFileSize(bytes: size)
        }
        
        return size / width
    }
    
    func readEntry(slot: UInt64) throws -> IndexEntry {
        let offset = try byteOffset(for: slot)
        let bytes = try file.readExactly(IndexEntry.byteCount, at: offset)
        return try IndexEntry.decode(bytes)
    }
    
    func writeEntry(_ entry: IndexEntry, at slot: UInt64) throws {
        let offset = try byteOffset(for: slot)
        try file.writeAll(entry.encode(), at: offset)
    }
    
    /// Shifts the suffix right by one slot and returns the number of bytes moved.
    /// The caller supplies an insertion slot in 0...count.
    func makeRoom(at slot: UInt64, count: UInt64) throws -> UInt64 {
        let width = UInt64(IndexEntry.byteCount)
        let chunkCapacity = width * 1_024
        let start = try byteOffset(for: slot)
        var end = try byteOffset(for: count)
        var bytesMoved: UInt64 = 0
        
        while end > start {
            let chunkLength = min(end - start, chunkCapacity)
            let source = end - chunkLength
            let bytes = try file.readExactly(Int(chunkLength), at: source)
            
            try file.writeAll(bytes, at: source + width)
            bytesMoved += chunkLength
            end = source
        }
        
        return bytesMoved
    }
    
    private func byteOffset(for slot: UInt64) throws -> UInt64 {
        let width = UInt64(IndexEntry.byteCount)
        let (offset, overflow) = slot.multipliedReportingOverflow(by: width)
        
        guard !overflow else {
            throw SortedIndexError.slotOffsetOverflow(slot: slot)
        }
        
        return offset
    }
    
    /// Finds an insertion slot.
    /// Returns the first slot with an ID greater than or equal to `id`.
    /// Returns total number of entries if no such slot exists.
    func lowerBound(_ id: UInt32) throws -> UInt64 {
        var low: UInt64 = 0
        var high = try entryCount()
        
        while low < high {
            let middle = low + (high - low) / 2
            let entry = try readEntry(slot: middle)
            
            if entry.id < id {
                low = middle + 1
            } else {
                high = middle
            }
        }
        
        return low
    }
}
