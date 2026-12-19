import Testing

// Fails on purpose to show that a failing test fails the CI check (#119). Reverted before merge.
@Test func ciFailsWhenATestFails() {
    #expect(Bool(false))
}
