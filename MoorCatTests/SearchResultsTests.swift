import Foundation
import Testing
@testable import MoorCat

private let zoe = ContactID(rawValue: 1)
private let bob = ContactID(rawValue: 2)
private let cleo = ContactID(rawValue: 3)

private func day(_ month: Int) -> Date { Date(timeIntervalSince1970: 1_767_225_600 + Double(month - 1) * 30 * 86_400) }

private func note(_ id: UInt, _ content: String, month: Int = 1) -> Note {
    Note(id: id, date: day(month), content: content)
}

private func person(_ id: ContactID, _ first: String, archived: Bool = false, circles: [String] = [], notes: [Note] = []) -> Person {
    var person = Sample.person(id.rawValue, first, archived: archived, circles: circles)
    person.details.notes = ContactNotes(notes)
    return person
}

/// Zoë and Bob, with Cleo archived, four notes and two activities.
private let snapshot = Sample.snapshot(
    Directory(people: [
        person(zoe, "Zoë", circles: ["Family"], notes: [note(10, "Likes the boat", month: 2), note(11, "Allergic to nuts", month: 5)]),
        person(bob, "Bob", notes: [note(12, "Sold his BOAT to Zoë", month: 6)]),
        person(cleo, "Cleo", archived: true, circles: ["Family"], notes: [note(13, "Boat trip in Málaga", month: 3)]),
    ], rows: [], activities: [
        Activity(id: 20, title: "Boat race", date: day(1), location: "", description: "", participants: [bob]),
        Activity(id: 21, title: "Dinner", date: day(4), location: "", description: "", participants: [zoe]),
    ]),
    journal: Journal([note(14, "Painted the boat", month: 4), note(15, "Rain", month: 7)])
)

@Suite struct SearchResultsTests {
    @Test func aWordFindsContactsActivitiesAndNotes() {
        let results = snapshot.search("zoe")
        #expect(results.people.map(\.id) == [zoe])
        #expect(results.activities.map(\.id) == [21], "by the name of a participant")
        #expect(results.notes.map(\.id) == [12])
    }

    @Test func notesOfContactsAndTheJournalAreInOneOrderAndNameTheirOwner() {
        let notes = snapshot.search("boat").notes
        #expect(notes.map(\.id) == [12, 14, 13, 10], "newest first, also the note of an archived contact")
        #expect(notes.map(\.owner) == [bob, nil, cleo, zoe])
    }

    @Test(arguments: ["malaga", "MÁLAGA", "  Ma\u{301}laga "])
    func caseAccentsAndOuterSpaceDoNotMatter(_ query: String) {
        #expect(snapshot.search(query).notes.map(\.id) == [13])
    }

    @Test func textMatchesInEitherUnicodeForm() {
        let name = "한글"
        let snapshot = Sample.snapshot(Directory(people: [], rows: []),
                                       journal: Journal([note(1, name.precomposedStringWithCanonicalMapping),
                                                         note(2, name.decomposedStringWithCanonicalMapping)]))
        #expect(snapshot.search(name.precomposedStringWithCanonicalMapping).notes.map(\.id) == [2, 1])
        #expect(snapshot.search(name.decomposedStringWithCanonicalMapping).notes.map(\.id) == [2, 1])
    }

    @Test func aNoteNeedsTheWordsInTheirOrder() {
        #expect(snapshot.search("the boat").notes.map(\.id) == [14, 10])
        #expect(snapshot.search("boat the").notes.isEmpty)
    }

    @Test func nothingFound() {
        #expect(snapshot.search("submarine").isEmpty)
        #expect(!snapshot.search("rain").isEmpty, "a note alone is a result")
        #expect(!snapshot.search("race").isEmpty, "an activity alone is a result")
    }

    @Test func aCircleFindsOnlyItsContacts() {
        let results = snapshot.search("zoe", circle: "Family")
        #expect(results.people.map(\.id) == [zoe])
        #expect(results.activities.isEmpty)
        #expect(results.notes.isEmpty)
        #expect(snapshot.search("boat", circle: "Family").isEmpty)
    }

    @Test(arguments: ["", "  \n"])
    func aBlankQueryIsTheContactList(_ query: String) {
        let results = snapshot.search(query, sort: .nameDescending)
        #expect(results.people.map(\.id) == [zoe, bob])
        #expect(results.activities.isEmpty)
        #expect(results.notes.isEmpty)
        #expect(snapshot.search(query, includeArchived: true).people.map(\.id) == [bob, cleo, zoe])
    }

    @Test func aSectionIsCutShortOnlyBesideAnother() {
        #expect(snapshot.search("zoe").sectionLimit == 5)
        #expect(snapshot.search("rain").sectionLimit == nil, "only notes")
        #expect(snapshot.search("cleo").sectionLimit == nil, "only a contact")
        #expect(snapshot.search("").sectionLimit == nil)
    }
}

/// What the note page shows, for a note on contact 3 and for one in the journal.
@Suite @MainActor struct NotePageTests {
    private func signedIn(_ owner: Int?) async -> AppModel {
        let server = NoteServer(notes: [
            Fixture.note(7, owner: owner, date: "2026-11-02T00:00:00Z", content: "Old"),
            Fixture.note(8, owner: 3, date: "2026-11-03T00:00:00Z", content: "Another"),
            Fixture.note(9, owner: nil, date: "2026-11-04T00:00:00Z", content: "Another"),
        ], contacts: [3])
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        return model
    }

    @Test(arguments: [3, nil])
    func theNoteFollowsAnEditAndGoesWithADelete(owner: Int?) async throws {
        let model = await signedIn(owner)
        let before = try #require(model.snapshot?.note(7))
        #expect(before.note.content == "Old")
        #expect(before.owner?.rawValue == owner.map(UInt.init))

        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await editor.open()
        editor.draft.content = "New"
        await editor.save()
        let after = try #require(model.snapshot?.note(7))
        #expect(after.note.content == "New")
        #expect(after.home == before.home)
        #expect(model.snapshot?.search("new").notes.map(\.id) == [7])

        let remover = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await remover.open()
        await remover.delete()
        #expect(remover.phase == .finished)
        #expect(model.snapshot?.note(7) == nil)
        #expect(model.snapshot?.search("new").isEmpty == true)
        #expect(model.snapshot?.search("another").notes.map(\.id) == [9, 8], "the other notes stay")
    }
}
