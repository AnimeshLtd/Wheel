/// Each database engine supplies its own implementation of this simple protocol.
protocol Database {
    mutating func put(_ account: Account) throws
    mutating func get(_ id: UInt32) throws -> Account?
}
