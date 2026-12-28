import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<ActivityResource>

private let alice = ContactID(rawValue: 3)
private let bob = ContactID(rawValue: 4)
private let carol = ContactID(rawValue: 5)
private let people = [3: "Alice", 4: "Bob", 5: "Carol"]

/// Activity 7 with Alice and Bob, a date with a time of day, and a key this app doesn't know.
private func hike(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.activity(7, title: "Hike", date: "2026-11-02T14:30:15.123456Z", location: "Ridge", description: "Long")
        .merging(["participants": [3, 4], "future": ["x": 1]]) { $1 }
        .merging(extra) { $1 }
}

private func methods(_ server: ActivityServer, after start: Int = 0) -> [String] {
    server.requests.dropFirst(start).map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

private func opened(_ server: ActivityServer) async throws -> (MeerkatClient, ServerCopy<ActivityResource>, ActivityDraft) {
    let client = server.client()
    let base = try await client.fetch(ActivityResource.self, 7)
    return (client, base, ActivityResource.draft(of: base.value))
}

@Suite struct ActivityResourceTests {
    @Test func parsesEveryUserFieldAndTheParticipants() throws {
        var record = jsonObject(hike())
        record["contacts"] = .array([3, 4].map { .object(jsonObject(Fixture.contact($0, "P\($0)"))) })
        let value = try #require(ActivityResource.parse(record))
        #expect(ActivityResource.draft(of: value) == ActivityDraft(
            title: "Hike", day: CalendarDay(2026, 11, 2), location: "Ridge", description: "Long",
            participants: [alice, bob]))

        record["contacts"] = nil
        #expect(ActivityResource.parse(record)?.participants == [], "Go's omitempty drops an empty list")
        record["contacts"] = .array([.object(["firstname": .string("No ID")])])
        #expect(ActivityResource.parse(record) == nil)
        record["contacts"] = nil
        record["date"] = .string("soon")
        #expect(ActivityResource.parse(record) == nil)
    }

    @Test func aNewActivityStartsWithThePagesContactChosen() {
        let draft = ActivityResource.newDraft(in: .contact(alice), today: .now)
        #expect(draft == ActivityDraft(title: "", day: CalendarDay(.now, in: .current), location: "", description: "",
                                       participants: [alice]))
        #expect(ActivityResource.problems(draft) == ["Give the activity a title."])
    }

    @Test func aNewActivityFromTheTabStartsWithNoOne() {
        let draft = ActivityResource.newDraft(in: .tab, today: .now)
        #expect(draft == ActivityResource.newDraft(today: .now))
        #expect(draft.participants.isEmpty)
    }

    @Test func problemsFollowTheFormAndCountScalars() {
        let fine = ActivityDraft(title: String(repeating: "é", count: 200), day: CalendarDay(2026, 12, 11),
                                 location: String(repeating: "é", count: 300),
                                 description: String(repeating: "é", count: 2000), participants: [])
        #expect(ActivityResource.problems(fine).isEmpty)
        var bad = fine
        bad.title += "é"
        bad.location += "é"
        bad.description += "é"
        #expect(ActivityResource.problems(bad) == [
            "A title can hold up to 200 characters.", "A location can hold up to 300 characters.",
            "A description can hold up to 2,000 characters.",
        ])
        bad.title = " \n"
        #expect(ActivityResource.problems(bad).first == "Give the activity a title.")
    }

    @Test func editsHoldOnlyWhatChangedWithParticipantsSorted() {
        let base = ActivityDraft(title: "Hike", day: CalendarDay(2026, 11, 2), location: "Ridge", description: "Long",
                                 participants: [alice, bob])
        #expect(ActivityResource.edits(base, from: base).isEmpty)
        var draft = base
        draft.title = "Walk"
        #expect(ActivityResource.edits(draft, from: base) == ["title": .string("Walk")])
        draft.participants = [carol, alice]
        draft.start(on: CalendarDay(2026, 12, 1))
        #expect(ActivityResource.edits(draft, from: base) == [
            "title": .string("Walk"), "date": .string("2026-12-01T00:00:00Z"),
            "contact_ids": .array([.integer(3), .integer(5)]),
        ])
    }

    @Test(arguments: [
        (CalendarDay(2026, 11, 3), CalendarDay(2026, 11, 5)), (CalendarDay(2026, 11, 5), CalendarDay(2026, 11, 5)),
        (CalendarDay(2026, 10, 1), CalendarDay(2026, 11, 5)), (CalendarDay(2026, 11, 6), CalendarDay(2026, 11, 9)),
        (CalendarDay(2026, 12, 30), CalendarDay(2027, 1, 2)),
    ])
    func onlyAStartAfterTheEndMovesTheEndAndKeepsTheLength(_ start: CalendarDay, _ end: CalendarDay) {
        var draft = ActivityDraft(title: "Hike", day: CalendarDay(2026, 11, 2), endDay: CalendarDay(2026, 11, 5),
                                  location: "", description: "", participants: [])
        draft.start(on: start)
        #expect(draft.day == start)
        #expect(draft.endDay == end)
    }

    @Test func anEndOnTheFirstDayIsNoEnd() {
        var draft = ActivityDraft(title: "Hike", day: CalendarDay(2026, 11, 2), endDay: CalendarDay(2026, 11, 2),
                                  location: "", description: "", participants: [])
        #expect(ActivityResource.normalized(draft).endDay == nil)
        draft.endDay = CalendarDay(2026, 11, 3)
        #expect(ActivityResource.normalized(draft).endDay == CalendarDay(2026, 11, 3))
    }

    @Test func theDaysOfAnActivity() throws {
        let start = "2026-11-02T00:00:00Z"
        let oneDay = try #require(ActivityResource.parse(jsonObject(hike(["date": start, "end_date": NSNull()]))))
        let trip = try #require(ActivityResource.parse(jsonObject(hike(["date": start, "end_date": "2026-11-05T00:00:00Z"]))))
        #expect(oneDay.formattedDays == oneDay.date.formattedMeerkatDay)
        #expect(trip.formattedDays == "\(oneDay.formattedDays) – \(try #require(trip.endDate).formattedMeerkatDay)")
        #expect(ActivityResource.parse(jsonObject(hike(["end_date": "soon"]))) == nil)
    }

    @Test func theCheckReadsThePagesContactWhileTheDraftKeepsIt() {
        var draft = ActivityResource.newDraft(in: .contact(bob), today: .now)
        draft.participants = [carol, bob]
        #expect(ActivityResource.list(for: draft, in: .contact(bob)).path == "contacts/4/activities")
        draft.participants = [carol, alice]
        #expect(ActivityResource.list(for: draft, in: .contact(bob)).path == "contacts/3/activities", "the smallest id otherwise")
        #expect(ActivityResource.list(for: draft, in: .tab).path == "contacts/3/activities")
    }

    @Test func thePatchMovesTheActivityBetweenPagesAndIsIdempotent() throws {
        let person = { (id: Int) in
            Person(id: ContactID(rawValue: UInt(id)), firstName: people[id]!, lastName: "", nickname: "", birthday: nil,
                   isArchived: false, thumbnail: .none, photo: nil, details: ContactDetails())
        }
        let activity = Activity(id: 7, title: "Hike", date: .now, location: "", description: "", participants: [alice, bob])
        let snapshot = Snapshot(directory: Directory(people: [3, 4, 5].map(person), rows: [], activities: [activity]),
                                journal: Journal([]), fieldSettings: .default, fetchedAt: .now)
        let moved = Activity(id: 7, title: "Walk", date: .now, location: "", description: "", participants: [alice, carol])

        let once = try #require(ActivityResource.patch(snapshot, .saved(moved)))
        let twice = try #require(ActivityResource.patch(once, .saved(moved)))

        for patched in [once, twice] {
            #expect(patched.directory.activities.map(\.title) == ["Walk"])
            #expect(patched.directory.page(for: bob)?.activities.isEmpty == true)
            #expect(patched.directory.page(for: carol)?.activities.map(\.activity.title) == ["Walk"])
        }
        let deleted = try #require(ActivityResource.patch(twice, .deleted(moved)))
        #expect(deleted.directory.activities.isEmpty)
        #expect(deleted.directory.page(for: alice)?.activities.isEmpty == true)
    }
}

@Suite struct ActivityUpdateTests {
    @Test func anEndDateIsSetKeptAndTakenAway() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people, release: .v2)
        let (client, base, fresh) = try await opened(server)
        #expect(fresh.endDay == nil)
        var draft = fresh
        draft.endDay = CalendarDay(2026, 11, 5)
        let dated = try await client.update(base, to: draft)
        #expect(server.activity(7)?["end_date"] == .string("2026-11-05T00:00:00Z"))
        #expect(ActivityResource.draft(of: dated.value) == draft)

        let end = draft.endDay
        draft.title = "Walk"
        #expect(ActivityResource.edits(draft, from: ActivityResource.draft(of: dated.value)) == ["title": .string("Walk")])
        let renamed = try await client.update(dated, to: draft)
        #expect(renamed.value.endDate.map { CalendarDay($0, in: .gmt) } == end)

        draft.endDay = nil
        let shortened = try await client.update(renamed, to: draft)
        #expect(ActivityServer.body(try #require(server.requests.last))["end_date"] == .null)
        #expect(shortened.value.endDate == nil)
    }

    @Test func aTitleEditSendsTheServersOwnKeysAndKeepsTheParticipants() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.title = "Walk"

        let saved = try await client.update(base, to: draft)

        #expect(methods(server) == ["GET /api/v1/activities/7", "GET /api/v1/activities/7", "PUT /api/v1/activities/7"],
                "the bare PUT reply is read with no extra GET")
        var expected = jsonObject(hike())
        expected["participants"] = nil
        expected["title"] = .string("Walk")
        #expect(ActivityServer.body(try #require(server.requests.last)) == expected,
                "no contacts and no contact_ids: the server keeps the participants")
        #expect(saved.value.title == "Walk")
        #expect(saved.value.participants == [alice, bob])
        #expect(server.participants(7) == [3, 4])
    }

    @Test func changedParticipantsAreSentAndClearingAFieldClearsIt() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.participants = [carol, alice]
        draft.location = ""

        let saved = try await client.update(base, to: draft)

        let body = ActivityServer.body(try #require(server.requests.last))
        #expect(body["contact_ids"] == .array([.integer(3), .integer(5)]))
        #expect(body["location"] == .string(""))
        #expect(ActivityResource.draft(of: saved.value) == draft)
        #expect(server.participants(7) == [3, 5])
    }

    @Test func aParticipantChangeOnTheServerIsAConflict() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        server.edit(7, touch: false) { _, participants in participants.remove(4) }
        draft.title = "Walk"

        let latest = try await client.fetch(ActivityResource.self, 7)
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(base, to: draft) }
        #expect(!server.writes.contains { $0.hasPrefix("PUT") })
    }

    @Test func aParticipantsRenameIsNotAConflict() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        server.rename(4, to: "Robert")
        draft.title = "Walk"

        _ = try await client.update(base, to: draft)

        #expect(server.activity(7)?["title"] == .string("Walk"))
    }

    @Test func aTimedOutParticipantEditThatLandedSucceedsOnRetryWithoutWritingAgain() async throws {
        let timeOut = Mutex(true)
        let server = ActivityServer(activities: [hike()], contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "PUT", timeOut.withLock({ $0 }) { throw URLError(.timedOut) }
            return reply
        }
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.participants = [alice, carol]

        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) { try await client.update(base, to: draft) }
        let saved = try await client.update(base, to: draft)

        #expect(saved.value.participants == [alice, carol])
        #expect(server.writes == ["PUT /api/v1/activities/7"])
    }

    @Test func aDeletedActivityIsGone() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        server.remove(7)
        draft.title = "Walk"

        await #expect(throws: Failure.gone) { try await client.update(base, to: draft) }
    }
}

@Suite struct ActivityCreateTests {
    private let draft = ActivityDraft(title: "Dinner", day: CalendarDay(2026, 12, 20), location: "Home", description: "",
                                      participants: [bob, alice])

    @Test func postsEveryFieldAndTheParticipantsAndReadsTheWrappedReply() async throws {
        let server = ActivityServer(activities: [], contacts: people)

        let created = try await server.client().create(ActivityResource.self, draft, in: .contact(alice), knownKeys: [])

        #expect(methods(server) == ["POST /api/v1/activities"])
        #expect(ActivityServer.body(server.requests[0]) == [
            "title": .string("Dinner"), "date": .string("2026-12-20T00:00:00Z"), "location": .string("Home"),
            "description": .string(""), "contact_ids": .array([.integer(3), .integer(4)]),
        ])
        #expect(ActivityResource.draft(of: created.value) == draft)
    }

    @Test func aNewActivitySendsItsEndDate() async throws {
        let server = ActivityServer(activities: [], contacts: people, release: .v2)
        var trip = draft
        trip.endDay = CalendarDay(2026, 12, 22)

        let created = try await server.client().create(ActivityResource.self, trip, in: .contact(alice), knownKeys: [])

        #expect(ActivityServer.body(server.requests[0])["end_date"] == .string("2026-12-22T00:00:00Z"))
        #expect(ActivityResource.draft(of: created.value) == trip)
        #expect(try await server.client().activities() == [created.value])
    }

    @Test func aTimedOutPostThatLandedIsFoundInTheAnchorsListWithoutPostingAgain() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }
        var draft = draft
        draft.participants = [carol, bob]

        let found = try await server.client().create(ActivityResource.self, draft, in: .contact(alice), knownKeys: [7])

        #expect(found.key == 101)
        #expect(methods(server) == ["POST /api/v1/activities", "GET /api/v1/contacts/4/activities"],
                "Alice left the draft, so the check reads the smallest participant's list")
    }

    @Test func aPostThatDidNotLandIsNotSaved() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people) { request, meerkat in
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return try meerkat(request)
        }

        await #expect(throws: Failure.notSaved(.unreachable(.timedOut))) {
            try await server.client().create(ActivityResource.self, draft, in: .contact(alice), knownKeys: [7])
        }
        #expect(methods(server) == ["POST /api/v1/activities", "GET /api/v1/contacts/3/activities"])
    }

    /// 120 newer activities push the new one to the second page. Activity 8 differs from it only in
    /// its participant.
    @Test(arguments: [ActivityHome.tab, .contact(alice)])
    func aTimedOutPostWithNoPeopleIsFoundInTheListOfAllActivities(_ home: ActivityHome) async throws {
        let newer = (200..<320).map { Fixture.activity($0, title: "Newer", date: "2026-12-22T00:00:00Z") }
        let twin = Fixture.activity(8, title: "Dinner", date: "2026-12-20T00:00:00Z", location: "Home")
            .merging(["participants": [3]]) { $1 }
        let server = ActivityServer(activities: newer + [twin], contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }
        var draft = draft
        draft.participants = []

        let found = try await server.client().create(ActivityResource.self, draft, in: home,
                                                     knownKeys: Set(200..<320))

        #expect(found.key == 101)
        #expect(found.value.participants.isEmpty)
        #expect(methods(server) == ["POST /api/v1/activities", "GET /api/v1/activities", "GET /api/v1/activities"])
        #expect(ActivityServer.body(server.requests[0])["contact_ids"] == .array([]))
    }

    @Test func anUnknownParticipantIsGoneAndStoresNothing() async throws {
        let server = ActivityServer(activities: [], contacts: people)
        var draft = draft
        draft.participants = [alice, ContactID(rawValue: 99)]

        await #expect(throws: Failure.gone) {
            try await server.client().create(ActivityResource.self, draft, in: .contact(alice), knownKeys: [])
        }
        #expect(server.activity(101) == nil)
    }
}

@Suite struct ActivityDeleteTests {
    @Test func deleteRemovesTheActivity() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, _) = try await opened(server)

        try await client.delete(base)

        #expect(server.activity(7) == nil)
    }

    @Test func anActivityWhoseParticipantsChangedIsNotDeleted() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let (client, base, _) = try await opened(server)
        server.edit(7, touch: false) { _, participants in participants.insert(5) }

        let latest = try await client.fetch(ActivityResource.self, 7)
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.delete(base) }
        #expect(server.activity(7) != nil)
    }
}

@Suite @MainActor struct ActivityEditorTests {
    private func signedIn(_ server: ActivityServer) async -> AppModel {
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        return model
    }

    private func titles(on id: ContactID, in model: AppModel) -> [String] {
        model.directory.page(for: id)?.activities.map(\.activity.title) ?? []
    }

    @Test func aNewActivityShowsOnEveryParticipantsPage() async throws {
        let server = ActivityServer(activities: [], contacts: people)
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ActivityResource>.new(in: .contact(alice))))
        #expect(editor.draft.participants == [alice])
        #expect(!editor.hasChanges, "the chosen page contact is not a change")

        editor.draft.title = "Dinner"
        editor.draft.participants.insert(carol)
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(titles(on: alice, in: model) == ["Dinner"])
        #expect(titles(on: carol, in: model) == ["Dinner"])
        #expect(titles(on: bob, in: model).isEmpty)
    }

    @Test func removingAParticipantTakesTheActivityOffTheirPage() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let model = await signedIn(server)
        #expect(titles(on: bob, in: model) == ["Hike"])
        let editor = try #require(model.editor(EditTarget<ActivityResource>.existing(7)))
        await editor.open()

        editor.draft.participants = [alice]
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(titles(on: alice, in: model) == ["Hike"])
        #expect(titles(on: bob, in: model).isEmpty)
    }

    @Test func anActivityWithNoPeopleIsCreatedEditedAndDeleted() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let model = await signedIn(server)
        let adding = try #require(model.editor(EditTarget<ActivityResource>.new(in: .tab)))
        adding.draft.title = "Museum"
        await adding.save()
        #expect(adding.phase == .finished)
        let id = try #require(adding.savedKey)
        #expect(server.participants(id) == [])
        #expect(Set(model.directory.activities.map(\.title)) == ["Hike", "Museum"])

        let editing = try #require(model.editor(EditTarget<ActivityResource>.existing(id)))
        await editing.open()
        editing.draft.location = "Boston"
        await editing.save()
        await model.refresh()
        #expect(model.directory.activities.first { $0.id == id }?.location == "Boston", "a refresh keeps it")

        let deleting = try #require(model.editor(EditTarget<ActivityResource>.existing(id)))
        await deleting.open()
        await deleting.delete()
        #expect(server.activity(id) == nil)
        #expect(model.directory.activities.map(\.title) == ["Hike"])
    }

    @Test func removingEveryoneKeepsTheActivityOffEveryPage() async throws {
        let server = ActivityServer(activities: [hike()], contacts: people)
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ActivityResource>.existing(7)))
        await editor.open()

        editor.draft.participants = []
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(server.participants(7) == [])
        #expect(titles(on: alice, in: model).isEmpty)
        #expect(model.directory.activities.map(\.title) == ["Hike"])
    }

    @Test func aGoneNewActivityKeepsItsDraft() async throws {
        let server = ActivityServer(activities: [], contacts: people)
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ActivityResource>.new(in: .contact(alice))))
        editor.draft.title = "Dinner"
        editor.draft.participants.insert(ContactID(rawValue: 99))

        await editor.save()

        #expect(editor.alert == .gone)
        #expect(editor.phase == .editing)
        #expect(editor.draft.title == "Dinner")
    }
}
