import Testing
@testable import MoorCat

private func person(_ raw: UInt, _ first: String, archived: Bool = false) -> Person {
    Person(id: ContactID(rawValue: raw), firstName: first, lastName: "Smith", nickname: "", birthday: nil,
           isArchived: archived, thumbnailJPEG: nil, photo: nil, details: ContactDetails())
}

private let directory = Directory(people: [
    person(1, "Dana"), person(2, "Ann"), person(3, "Carl", archived: true), person(4, "Bea"), person(5, "Abe"),
], rows: [])

private func names(_ people: [Person]) -> [String] { people.map(\.firstName) }

@Suite struct ParticipantChoicesTests {
    @Test func pinnedPeopleComeFirstInDisplayOrderArchivedIncluded() {
        let choices = ParticipantChoices(directory: directory, pinned: [ContactID(rawValue: 1), ContactID(rawValue: 3)],
                                         query: "")
        #expect(names(choices.pinned) == ["Carl", "Dana"])
        #expect(names(choices.others) == ["Abe", "Ann", "Bea"], "an unpinned archived contact stays out, as in the list")
        #expect(choices.unknown.isEmpty)
    }

    @Test func aPinnedIDTheDirectoryLacksIsListedSoItCanBeRemoved() {
        let choices = ParticipantChoices(directory: directory, pinned: [ContactID(rawValue: 9), ContactID(rawValue: 2)],
                                         query: "")
        #expect(names(choices.pinned) == ["Ann"])
        #expect(choices.unknown == [ContactID(rawValue: 9)])
    }

    @Test func aSearchNarrowsBothGroups() {
        let choices = ParticipantChoices(directory: directory, pinned: [ContactID(rawValue: 2), ContactID(rawValue: 9)],
                                         query: "a")
        #expect(names(choices.pinned) == ["Ann"])
        #expect(choices.unknown.isEmpty, "an unknown contact matches no search")
        #expect(names(choices.others) == ["Abe", "Bea", "Dana", "Carl"], "archived hits last, as the contact list")
    }
}
