struct ContactID: Hashable, Comparable, Sendable {
    let rawValue: UInt
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}
