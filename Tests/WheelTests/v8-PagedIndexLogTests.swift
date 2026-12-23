import Foundation
import Testing
@testable import Wheel

@Test("Page I/O stays bounded and range scans follow key order after reopening")
func splitsAndReopen() throws {
    try withDemoDirectory { directory in
        let logPath = directory.appendingPathComponent("accounts.log").path
        let indexPath = directory.appendingPathComponent("accounts.idx").path

        do {
            let store = try PagedIndexLog(logPath: logPath, indexPath: indexPath)
            for id in stride(from: UInt32(512), through: 174, by: -1) {
                try store.put(Account(id: id, balance: Int64(id)))
            }

            store.resetIO()
            try store.put(Account(id: 173, balance: 173))
            #expect(store.io == IndexPageIO(pageReads: 1, pageWrites: 1, splits: 0))
            #expect(store.pageCount == 1)

            store.resetIO()
            try store.put(Account(id: 512, balance: Int64.min))
            #expect(store.io == IndexPageIO(pageReads: 1, pageWrites: 1, splits: 0))

            store.resetIO()
            try store.put(Account(id: 172, balance: 172))
            #expect(store.io == IndexPageIO(pageReads: 1, pageWrites: 2, splits: 1))
            #expect(store.pageCount == 2)

            for id in stride(from: UInt32(171), through: 1, by: -1) {
                try store.put(Account(id: id, balance: Int64(id)))
            }
            #expect(store.pageCount == 3)
        }

        let index = try PositionalFile(path: indexPath)
        #expect(try index.sizeInBytes() == 3 * 4_096)
        // After the second split, page 0 links to page 2, which links to page 1.
        #expect(try index.readExactly(16, at: 0) == Data([
            170, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0,
        ]))
        #expect(try index.readExactly(8, at: 2 * 4_096 + 8) == Data([
            1, 0, 0, 0, 0, 0, 0, 0,
        ]))

        let reopened = try PagedIndexLog(logPath: logPath, indexPath: indexPath)
        #expect(reopened.io == IndexPageIO())
        #expect(try reopened.get(171) == Account(id: 171, balance: 171))
        #expect(reopened.io == IndexPageIO(pageReads: 1, pageWrites: 0, splits: 0))
        #expect(try reopened.get(513) == nil)
        #expect(try reopened.range(340, 339).isEmpty)

        reopened.resetIO()
        let expected = (UInt32(1)...512).map { id in
            Account(id: id, balance: id == 512 ? Int64.min : Int64(id))
        }
        #expect(try reopened.range(0, UInt32.max) == expected)
        #expect(reopened.io == IndexPageIO(pageReads: 3, pageWrites: 0, splits: 0))

        reopened.resetIO()
        #expect(try reopened.range(169, 170) == Array(expected[168..<170]))
        #expect(reopened.io.pageReads == 1)
    }
}

@Test("An empty index reopens and accepts the maximum account ID")
func emptyReopen() throws {
    try withDemoDirectory { directory in
        let logPath = directory.appendingPathComponent("accounts.log").path
        let indexPath = directory.appendingPathComponent("accounts.idx").path

        do {
            let store = try PagedIndexLog(logPath: logPath, indexPath: indexPath)
            #expect(store.pageCount == 1)
            #expect(throws: DatabaseWriteError.zeroID) {
                try store.put(Account(id: 0, balance: 1))
            }
        }

        let reopened = try PagedIndexLog(logPath: logPath, indexPath: indexPath)
        #expect(try reopened.range(0, UInt32.max).isEmpty)
        let account = Account(id: UInt32.max, balance: Int64.max)
        try reopened.put(account)
        #expect(try reopened.get(UInt32.max) == account)
    }
}

@Test("Reopening rejects a cycle in the page links")
func cyclicPageLinks() throws {
    try withDemoDirectory { directory in
        let logPath = directory.appendingPathComponent("accounts.log").path
        let indexPath = directory.appendingPathComponent("accounts.idx").path

        _ = try PagedIndexLog(logPath: logPath, indexPath: indexPath)
        let index = try PositionalFile(path: indexPath)
        try index.writeAll(Data(repeating: 0, count: 8), at: 8)

        #expect(throws: PagedIndexError.self) {
            try PagedIndexLog(logPath: logPath, indexPath: indexPath)
        }
    }
}
