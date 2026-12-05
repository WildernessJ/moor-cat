import Foundation
import Testing
@testable import MoorCat

@Suite struct NoteOrderTests {
    @Test func newestFirst() {
        let notes = ContactNotes([
            note(1, "2024-03-01T09:00:00Z"),
            note(2, "2026-11-30T09:00:00Z"),
            note(3, "2025-06-15T09:00:00Z"),
        ])
        #expect(notes.notes.map(\.id) == [2, 3, 1])
    }

    @Test func laterTimeOnTheSameDayComesFirst() {
        let notes = ContactNotes([
            note(1, "2026-12-01T21:47:45.196Z"),
            note(2, "2026-12-01T21:47:45.161Z"),
            note(3, "2026-12-01T08:00:00Z"),
        ])
        #expect(notes.notes.map(\.id) == [1, 2, 3])
    }

    @Test func sameInstantPutsTheHigherIdFirst() {
        let notes = ContactNotes([
            note(6, "2026-12-02T01:06:07Z"),
            note(9, "2026-12-02T01:06:07Z"),
            note(7, "2026-12-02T01:06:07Z"),
        ])
        #expect(notes.notes.map(\.id) == [9, 7, 6])
    }

    @Test func orderDependsOnlyOnTheSetOfNotes() {
        let all = [note(1, "2026-01-01T00:00:00Z"), note(2, "2026-01-01T00:00:00Z"), note(3, "2025-01-01T00:00:00Z")]
        #expect(ContactNotes(all) == ContactNotes(all.reversed()))
    }

    private func note(_ id: UInt, _ date: String) -> Note {
        Note(id: id, date: try! Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(date), content: "n\(id)")
    }
}
