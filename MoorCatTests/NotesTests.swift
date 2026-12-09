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

@Suite struct JournalTests {
    @Test func newestFirstThenHigherId() {
        let journal = Journal([
            note(1, "2025-06-15T09:00:00Z"),
            note(2, "2026-11-30T09:00:00Z"),
            note(4, "2026-11-30T09:00:00Z"),
            note(3, "2026-12-01T00:00:00Z"),
        ])
        #expect(journal.notes.map(\.id) == [3, 4, 2, 1])
    }

    @Test func aNoteSentTwiceShowsOnce() {
        let journal = Journal([
            note(1, "2026-12-01T00:00:00Z"),
            note(2, "2026-11-01T00:00:00Z"),
            note(1, "2026-12-01T00:00:00Z"),
        ])
        #expect(journal.notes.map(\.id) == [1, 2])
    }

    @Test func searchIgnoresCaseAndAccentsAndKeepsTheOrder() {
        let journal = Journal([
            note(1, "2026-01-01T00:00:00Z", "Café with Zoë"),
            note(2, "2026-02-01T00:00:00Z", "Bought coffee"),
            note(3, "2026-03-01T00:00:00Z", "CAFE again"),
        ])
        #expect(journal.matching("cafe").map(\.id) == [3, 1])
        #expect(journal.matching("  ZOE ").map(\.id) == [1])
        #expect(journal.matching("tea").isEmpty)
    }

    @Test func blankSearchListsEveryNote() {
        let journal = Journal([note(1, "2026-01-01T00:00:00Z"), note(2, "2026-02-01T00:00:00Z")])
        #expect(journal.matching("").map(\.id) == [2, 1])
        #expect(journal.matching("  \n").map(\.id) == [2, 1])
    }

    @Test func looksUpANoteById() {
        let journal = Journal([note(1, "2026-01-01T00:00:00Z", "first"), note(2, "2026-02-01T00:00:00Z", "second")])
        #expect(journal.note(1)?.content == "first")
        #expect(journal.note(3) == nil)
    }

    private func note(_ id: UInt, _ date: String, _ content: String? = nil) -> Note {
        Note(id: id, date: try! Date.ISO8601FormatStyle().parse(date), content: content ?? "n\(id)")
    }
}

@Suite struct NotePatchTests {
    @Test func upsertingTwiceEqualsOnceAndKeepsTheOrder() {
        let notes = ContactNotes([note(1, "2026-01-01T00:00:00Z"), note(2, "2026-03-01T00:00:00Z")])
        let moved = note(1, "2026-06-01T00:00:00Z")
        #expect(notes.upserting(moved).notes.map(\.id) == [1, 2])
        #expect(notes.upserting(moved).upserting(moved) == notes.upserting(moved))
        #expect(Journal(notes.notes).upserting(moved).upserting(moved) == Journal(notes.notes).upserting(moved))
    }

    @Test func removingAnAbsentNoteChangesNothing() {
        let notes = ContactNotes([note(1, "2026-01-01T00:00:00Z")])
        #expect(notes.removing(9) == notes)
        #expect(notes.removing(1) == .empty)
        #expect(Journal(notes.notes).removing(9) == Journal(notes.notes))
    }

    @Test func aNoteOnAContactOutsideTheSnapshotNeedsARefresh() {
        let snapshot = Sample.snapshot(Directory(people: [Sample.person(1, "Alice")], rows: []))
        let elsewhere = HomedNote(note: note(5, "2026-01-01T00:00:00Z"), home: .contact(ContactID(rawValue: 2)))
        #expect(NoteResource.patch(snapshot, .saved(elsewhere)) == nil)
        let here = HomedNote(note: note(5, "2026-01-01T00:00:00Z"), home: .contact(ContactID(rawValue: 1)))
        let patched = NoteResource.patch(snapshot, .saved(here))
        #expect(patched?.directory.page(for: ContactID(rawValue: 1))?.person.details.notes.notes.map(\.id) == [5])
        #expect(patched?.fetchedAt == snapshot.fetchedAt)
    }

    private func note(_ id: UInt, _ date: String) -> Note {
        Note(id: id, date: try! Date.ISO8601FormatStyle().parse(date), content: "n\(id)")
    }
}
