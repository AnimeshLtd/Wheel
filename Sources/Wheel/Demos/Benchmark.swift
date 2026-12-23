import Foundation

package func runBenchmark() throws {
    try withDemoDirectory { directory in
        print("store\tinsert\tupdate\tread\treopen\tbytes\tchecksum")
        
        try benchmarkStore(in: directory, name: "rewrite", open: RewriteDatabase.init(path:))
        try benchmarkStore(in: directory, name: "fixed", open: FixedLengthDatabase.init(path:))
        try benchmarkStore(in: directory, name: "directory", open: Directory.init(path:))
        try benchmarkStore(in: directory, name: "log", open: { path in
            try AppendOnlyLog(path: path)
        })
        try benchmarkStore(in: directory, name: "indexed", open: IndexedLog.init(path:))
        try benchmarkStore(in: directory, name: "compacting", open: CompactingLog.init(path:))
        
        let url = directory.appendingPathComponent("compacting")
        var log = try CompactingLog(path: url.path)
        let before = try demoFileSize(url)
        let (_, elapsed) = try measureDemo { try log.compact() }
        let after = try demoFileSize(url)
        print("compaction: \(elapsed), \(before) -> \(after) bytes")
    }
}

private func benchmarkStore<Engine: Database>(
    in directory: URL,
    name: String,
    open: (String) throws -> Engine
) throws {
    let initialAccounts: UInt32 = 1_000
    let operations: UInt32 = 2_000
    let url = directory.appendingPathComponent(name)
    
    func targetID(_ step: UInt32) -> UInt32 {
        1 + (step * 37) % initialAccounts
    }
    
    let insert: Duration
    let update: Duration
    let read: Duration
    let checksum: Int64
    
    do {
        var store = try open(url.path)
        
        (_, insert) = try measureDemo {
            for id in 1...initialAccounts {
                try store.put(Account(id: id, balance: Int64(id) * 100))
            }
        }
        
        (_, update) = try measureDemo {
            for step in 0..<operations {
                try store.put(Account(id: targetID(step), balance: Int64(step) * 1_000))
            }
        }
        
        (checksum, read) = try measureDemo {
            var sum: Int64 = 0
            for step in 0..<operations {
                if let account = try store.get(targetID(step)) {
                    sum += account.balance
                }
            }
            return sum
        }
    }
    
    let size = try demoFileSize(url)
    let (_, reopen) = try measureDemo { try open(url.path) }
    print("\(name)\t\(insert)\t\(update)\t\(read)\t\(reopen)\t\(size)\t\(checksum)")
}

func measureDemo<Value>(_ operation: () throws -> Value) rethrows -> (Value, Duration) {
    let clock = ContinuousClock()
    let start = clock.now
    let value = try operation()
    return (value, start.duration(to: clock.now))
}

func demoFileSize(_ url: URL) throws -> UInt64 {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let size = attributes[.size] as? NSNumber else {
        throw CocoaError(.fileReadUnknown)
    }
    return size.uint64Value
}

func withDemoDirectory(_ run: (URL) throws -> Void) throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent("wheel-\(UUID())")
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    try run(directory)
}
