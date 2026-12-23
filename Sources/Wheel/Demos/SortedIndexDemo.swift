import Foundation

package func runSortedIndexDemo() throws {
    try withDemoDirectory { directory in
        let log = directory.appendingPathComponent("accounts.log")
        let index = directory.appendingPathComponent("accounts.idx")
        let initialAccounts: UInt32 = 10_000
        
        do {
            let store = try SortedIndexedLog(logPath: log.path, indexPath: index.path)
            
            let (_, insert) = try measureDemo {
                for id in 2...(initialAccounts + 1) {
                    try store.put(Account(id: id, balance: 100))
                }
            }
            print("Ascending inserts: \(insert)")
            
            let (front, frontTime) = try measureDemo {
                try store.putMeasuringIO(Account(id: 1, balance: 200))
            }
            print("Front insertion: \(frontTime); shifted \(front.indexBytesShifted) index bytes")
            
            let (update, updateTime) = try measureDemo {
                try store.putMeasuringIO(Account(id: 1, balance: 300))
            }
            print("Existing-key update: \(updateTime); shifted \(update.indexBytesShifted) index bytes")
            
            let accounts = try store.range(2, 4)
            let rows = accounts.map { "\($0.id),\($0.balance)" }.joined(separator: "; ")
            print("Range [2, 4]: \(rows)")
            print("Index size: \(try demoFileSize(index)) bytes")
        }
        
        let reopened = try SortedIndexedLog(logPath: log.path, indexPath: index.path)
        if let account = try reopened.get(1) {
            print("After clean restart: id=\(account.id), balance=\(account.balance)")
        }
    }
}
