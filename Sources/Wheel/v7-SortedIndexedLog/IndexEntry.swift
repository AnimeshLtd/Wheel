import Foundation

enum IndexCodecError: Error {
    case wrongEntrySize(actual: Int)
}

/// A little-endian, 12-byte entry in the index file
struct IndexEntry: Equatable {
    static let byteCount = 12
    
    let id: UInt32
    let offset: UInt64
    
    func encode() -> Data {
        var bytes = Data()
        bytes.reserveCapacity(Self.byteCount)
        
        // id.littleEndian gives an integer whose in-memory bytes are in the file's byte order.
        // In this design, index file uses little-endian byte order.
        withUnsafeBytes(of: id.littleEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: offset.littleEndian) { bytes.append(contentsOf: $0) }
        
        return bytes
    }
    
    static func decode(_ bytes: Data) throws -> Self {
        guard bytes.count == byteCount else {
            throw IndexCodecError.wrongEntrySize(actual: bytes.count)
        }
        
        return bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            let id = buffer.loadUnaligned(as: UInt32.self)
            let offset = buffer.loadUnaligned(fromByteOffset: 4, as: UInt64.self)
            return Self(id: UInt32(littleEndian: id), offset: UInt64(littleEndian: offset))
        }
    }
}
