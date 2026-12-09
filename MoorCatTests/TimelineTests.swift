import Foundation
import Testing
@testable import MoorCat

@Suite struct ContactTimelineTests {
    @Test func newestFirstAcrossNotesAndActivities() {
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-01-01T00:00:00Z"), note(2, "2026-03-01T00:00:00Z")]),
            activities: [activity(1, "2026-02-01T00:00:00Z")]
        )
        #expect(items.map(\.id) == [.note(2), .activity(1), .note(1)])
    }

    @Test func onTheSameDayANoteComesBeforeAnActivity() {
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-05-01T00:00:00Z")]),
            activities: [activity(9, "2026-05-01T00:00:00Z")]
        )
        #expect(items.map(\.id) == [.note(1), .activity(9)])
    }

    @Test func onTheSameDayTheHigherIdComesFirstWithinAKind() {
        let notes = contactTimeline(
            notes: ContactNotes([note(3, "2026-05-01T00:00:00Z"), note(8, "2026-05-01T00:00:00Z")]),
            activities: []
        )
        #expect(notes.map(\.id) == [.note(8), .note(3)])
        let activities = contactTimeline(
            notes: .empty,
            activities: [activity(4, "2026-05-01T00:00:00Z"), activity(6, "2026-05-01T00:00:00Z")]
        )
        #expect(activities.map(\.id) == [.activity(6), .activity(4)])
    }

    @Test func sameDayTieOfBothKinds() {
        let day = "2026-05-01T00:00:00Z"
        let items = contactTimeline(
            notes: ContactNotes([note(2, day), note(5, day)]),
            activities: [activity(3, day), activity(7, day)]
        )
        #expect(items.map(\.id) == [.note(5), .note(2), .activity(7), .activity(3)])
    }

    @Test func orderDependsOnlyOnTheSetOfEntries() {
        let notes = [note(1, "2026-05-01T00:00:00Z"), note(2, "2026-04-01T00:00:00Z"), note(3, "2026-05-01T00:00:00Z")]
        let activities = [
            activity(1, "2026-05-01T00:00:00Z"), activity(2, "2026-06-01T00:00:00Z"), activity(3, "2026-04-01T00:00:00Z"),
        ]
        let expected: [TimelineItem.ID] = [.activity(2), .note(3), .note(1), .activity(1), .note(2), .activity(3)]
        #expect(contactTimeline(notes: ContactNotes(notes), activities: activities).map(\.id) == expected)
        #expect(contactTimeline(notes: ContactNotes([notes[2], notes[0], notes[1]]),
                                activities: activities.reversed()).map(\.id) == expected)
    }

    @Test func aNoteAndAnActivityWithTheSameIdAreBothShown() {
        let items = contactTimeline(
            notes: ContactNotes([note(5, "2026-05-01T00:00:00Z")]),
            activities: [activity(5, "2026-05-01T00:00:00Z")]
        )
        #expect(items.map(\.id) == [.note(5), .activity(5)])
    }

    @Test func blankNotesAreLeftOutAndContentIsTrimmed() {
        let kept = note(3, "2026-05-01T00:00:00Z", "  Hello\n")
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-06-01T00:00:00Z", ""), note(2, "2026-06-01T00:00:00Z", " \n\t "), kept]),
            activities: []
        )
        #expect(items == [.note(NoteRow(note: kept, row: DetailRow(label: kept.date.formattedMeerkatDay, value: "Hello", action: nil)))])
    }

    @Test func noNotesAndNoActivitiesIsEmpty() {
        #expect(contactTimeline(notes: .empty, activities: []).isEmpty)
    }

    @Test func anActivityKeepsItsOtherParticipants() {
        let shared = activity(1, "2026-05-01T00:00:00Z", others: [person(2, "Grace"), person(3, "Alan")])
        let items = contactTimeline(notes: .empty, activities: [shared])
        guard case .activity(let item) = items.first else {
            Issue.record("expected an activity, got \(items)")
            return
        }
        #expect(item.others.map(\.displayName) == ["Grace Smith", "Alan Smith"])
    }

    private func note(_ id: UInt, _ date: String, _ content: String? = nil) -> Note {
        Note(id: id, date: try! Date.ISO8601FormatStyle().parse(date), content: content ?? "n\(id)")
    }

    private func activity(_ id: UInt, _ date: String, others: [Person] = []) -> ContactActivity {
        ContactActivity(
            activity: Activity(id: id, title: "a\(id)", date: try! Date.ISO8601FormatStyle().parse(date), location: "",
                               description: "", participants: Set(others.map(\.id))),
            others: others
        )
    }

    private func person(_ raw: UInt, _ first: String) -> Person {
        Person(id: ContactID(rawValue: raw), firstName: first, lastName: "Smith", nickname: "", birthday: nil,
               isArchived: false, thumbnailJPEG: nil, photo: nil, details: ContactDetails())
    }
}
