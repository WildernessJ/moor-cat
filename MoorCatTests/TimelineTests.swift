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
        let shared = activity(1, "2026-05-01T00:00:00Z", people: [person(2, "Grace"), person(3, "Alan")])
        let items = contactTimeline(notes: .empty, activities: [shared])
        guard case .activity(let item) = items.first else {
            Issue.record("expected an activity, got \(items)")
            return
        }
        #expect(item.people.map(\.displayName) == ["Grace Smith", "Alan Smith"])
    }

    @Test func westOfUTCACompletionSortsByTheLocalDayItShows() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        // 20:00 on 23 December in New York, an instant after the midnight UTC that starts the 24th.
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-12-24T00:00:00Z"), note(2, "2026-12-23T00:00:00Z")]), activities: [],
            completions: [completion(3, "2026-12-24T01:00:00Z")], timeZone: newYork
        )
        #expect(items.map(\.id) == [.note(1), .completion(3), .note(2)])
    }

    @Test func eastOfUTCACompletionSortsByTheLocalDayItShows() throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        // 08:00 on 24 December in Tokyo, an instant before the midnight UTC that starts the 24th.
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-12-24T00:00:00Z"), note(2, "2026-12-23T00:00:00Z")]),
            activities: [activity(4, "2026-12-23T23:30:00Z")],
            completions: [completion(3, "2026-12-23T23:00:00Z")], timeZone: tokyo
        )
        #expect(items.map(\.id) == [.note(1), .completion(3), .activity(4), .note(2)])
    }

    @Test func atTheSameInstantNotesThenActivitiesThenCompletionsEachByIdDescending() {
        let day = "2026-05-01T00:00:00Z"
        let expected: [TimelineItem.ID] = [
            .note(5), .note(2), .activity(7), .activity(3), .completion(9), .completion(5),
        ]
        let completions = [completion(5, day), completion(9, day)]
        for completions in [completions, completions.reversed()] {
            let items = contactTimeline(
                notes: ContactNotes([note(2, day), note(5, day)]), activities: [activity(3, day), activity(7, day)],
                completions: completions, timeZone: .gmt
            )
            #expect(items.map(\.id) == expected)
        }
    }

    @Test func onTheSameDayTheLaterCompletionComesFirst() {
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-05-01T00:00:00Z")]), activities: [],
            completions: [completion(8, "2026-05-01T09:00:00Z"), completion(2, "2026-05-01T18:00:00Z")], timeZone: .gmt
        )
        #expect(items.map(\.id) == [.completion(2), .completion(8), .note(1)])
    }

    @Test func lifeEventsMergeByDayAndTheOnesWithNoYearOrNoDateComeAfterEverything() {
        let items = contactTimeline(
            notes: ContactNotes([note(1, "2026-05-01T00:00:00Z"), note(2, "1990-01-01T00:00:00Z")]),
            activities: [activity(4, "2026-05-01T00:00:00Z")], completions: [completion(5, "2026-05-01T00:00:00Z")],
            lifeEvents: ContactLifeEvents([
                lifeEvent(1, "someday"), lifeEvent(2, "--03-04"), lifeEvent(3, "2026-05-01"), lifeEvent(4, "2010-06-12"),
                lifeEvent(5, "--12-31"), lifeEvent(6, "2026-05-02"), lifeEvent(9, "2026-05-01"),
            ]),
            timeZone: .gmt
        )
        #expect(items.map(\.id) == [
            .lifeEvent(6), .note(1), .activity(4), .completion(5), .lifeEvent(9), .lifeEvent(3), .lifeEvent(4), .note(2),
            .lifeEvent(5), .lifeEvent(2), .lifeEvent(1),
        ])
    }

    @Test func aLifeEventKeepsItsOwnDayInEveryTimeZone() throws {
        for name in ["America/New_York", "Pacific/Kiritimati"] {
            let items = contactTimeline(
                notes: ContactNotes([note(1, "2026-12-24T00:00:00Z"), note(2, "2026-12-23T00:00:00Z")]), activities: [],
                lifeEvents: ContactLifeEvents([lifeEvent(3, "2026-12-24")]),
                timeZone: try #require(TimeZone(identifier: name))
            )
            #expect(items.map(\.id) == [.note(1), .lifeEvent(3), .note(2)])
        }
    }

    private func lifeEvent(_ id: UInt, _ date: String) -> LifeEvent {
        LifeEvent(id: id, type: "Moved", date: PartialDate(meerkat: date), note: "")
    }

    private func completion(_ id: UInt, _ date: String) -> ReminderCompletion {
        ReminderCompletion(id: id, message: "c\(id)", completedAt: try! Date.ISO8601FormatStyle().parse(date))
    }

    private func note(_ id: UInt, _ date: String, _ content: String? = nil) -> Note {
        Note(id: id, date: try! Date.ISO8601FormatStyle().parse(date), content: content ?? "n\(id)")
    }

    private func activity(_ id: UInt, _ date: String, people: [Person] = []) -> ActivityEntry {
        ActivityEntry(
            activity: Activity(id: id, title: "a\(id)", date: try! Date.ISO8601FormatStyle().parse(date), location: "",
                               description: "", participants: Set(people.map(\.id))),
            people: people
        )
    }

    private func person(_ raw: UInt, _ first: String) -> Person {
        Person(id: ContactID(rawValue: raw), firstName: first, lastName: "Smith", nickname: "", birthday: nil,
               isArchived: false, thumbnail: .none, photo: nil, details: ContactDetails())
    }
}
