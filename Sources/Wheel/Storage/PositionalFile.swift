import Darwin
import Foundation

enum FileIOError: Error {
    case invalidRange(offset: UInt64, count: Int)
    case systemCall(operation: String, code: Int32)
    case unexpectedEOF(offset: UInt64)
    case writeMadeNoProgress(offset: UInt64)
}

final class PositionalFile {
    private let descriptor: Int32
    
    init(path: String, createExclusively: Bool = false) throws {
        let flags = createExclusively ? O_RDWR | O_CREAT | O_EXCL : O_RDWR | O_CREAT
        let descriptor = path.withCString { pathPointer in
            Darwin.open(pathPointer, flags, mode_t(0o600))
        }
        guard descriptor >= 0 else {
            throw FileIOError.systemCall(operation: "open", code: errno)
        }
        self.descriptor = descriptor
    }
    
    deinit {
        _ = Darwin.close(descriptor)
    }
    
    func readExactly(_ count: Int, at offset: UInt64) throws -> Data {
        let position = try checkedPosition(offset, count: count)
        var data = Data(count: count)
        
        try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let start = buffer.baseAddress else { return }
            var completed = 0
            
            while completed < buffer.count {
                let currentOffset = position + off_t(completed)
                let result = Darwin.pread(
                    descriptor,
                    start.advanced(by: completed),
                    buffer.count - completed,
                    currentOffset
                )
                if result < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    throw FileIOError.systemCall(operation: "pread", code: code)
                }
                guard result > 0 else {
                    throw FileIOError.unexpectedEOF(offset: UInt64(currentOffset))
                }
                completed += result
            }
        }
        
        return data
    }
    
    func writeAll(_ data: Data, at offset: UInt64) throws {
        let position = try checkedPosition(offset, count: data.count)
        
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let start = buffer.baseAddress else { return }
            var completed = 0
            
            while completed < buffer.count {
                let currentOffset = position + off_t(completed)
                let result = Darwin.pwrite(
                    descriptor,
                    start.advanced(by: completed),
                    buffer.count - completed,
                    currentOffset
                )
                
                if result < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    throw FileIOError.systemCall(operation: "pwrite", code: code)
                }
                guard result > 0 else {
                    throw FileIOError.writeMadeNoProgress(offset: UInt64(currentOffset))
                }
                completed += result
            }
        }
    }
    
    func resize(to size: UInt64) throws {
        let length = try checkedPosition(size, count: 0)
        
        guard Darwin.ftruncate(descriptor, length) == 0 else {
            throw FileIOError.systemCall(operation: "ftruncate", code: errno)
        }
    }
    
    func sizeInBytes() throws -> UInt64 {
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0 else {
            throw FileIOError.systemCall(operation: "fstat", code: errno)
        }
        return UInt64(info.st_size)
    }
    
    private func checkedPosition(_ offset: UInt64, count: Int) throws -> off_t {
        guard count >= 0,
              let position = off_t(exactly: offset),
              let length = off_t(exactly: count),
              position <= off_t.max - length
        else {
            throw FileIOError.invalidRange(offset: offset, count: count)
        }
        return position
    }
}
