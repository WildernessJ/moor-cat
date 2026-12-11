import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<ReminderResource>

private let alice = ContactID(rawValue: 3)
private let today = CalendarDay(2026, 12, 11)

/// Reminder 7 on contact 3: weekly on fixed dates, due before `today`, with a key this app doesn't know.
private func weekly(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.reminder(7, owner: 3, message: "Call Ann", remindAt: "2026-12-01T00:00:00Z", recurrence: "weekly",
                     byMail: true, reoccurFromCompletion: false)
        .merging(["future": ["x": 1, "y": [NSNull(), 2.5]]]) { $1 }
        .merging(extra) { $1 }
}

private func once() -> [String: Any] {
    Fixture.reminder(8, owner: 3, message: "Return the book", remindAt: "2026-12-05T00:00:00Z")
}

private func methods(_ server: ReminderServer, after start: Int = 0) -> [String] {
    server.requests.dropFirst(start).map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

/// The row the user acted on: the snapshot's value, as a refresh downloads it.
private func seen(_ id: UInt, on server: ReminderServer) async throws -> OwnedReminder {
    try #require(ReminderResource.seen(id, in: try await server.client().snapshot()))
}

private func day(_ change: RecordChange<OwnedReminder>) -> CalendarDay? {
    if case .saved(let value) = change { value.reminder.day } else { nil }
}

@Suite struct ReminderResourceTests {
    @Test func parsesEveryUserFieldAndTheContact() throws {
        let value = try #require(ReminderResource.parse(jsonObject(weekly())))
        #expect(value.contact == alice)
        #expect(ReminderResource.draft(of: value) == ReminderDraft(
            message: "Call Ann", day: CalendarDay(2026, 12, 1), recurrence: .weekly, byMail: true,
            countsFromCompletion: false))
        let other = try #require(ReminderResource.parse(jsonObject(weekly(["recurrence": "fortnightly",
                                                                           "reoccur_from_completion": NSNull()]))))
        #expect(other.reminder.recurrence == .other("fortnightly"))
        #expect(!other.reminder.reoccursFromCompletion, "null reads as false, as in the snapshot")
        #expect(ReminderResource.parse(jsonObject(weekly(["contact_id": 0]))) == nil)
        #expect(ReminderResource.parse(jsonObject(weekly(["remind_at": "soon"]))) == nil)
    }

    @Test func aNewReminderStartsWithMeerkatsDefaults() {
        let draft = ReminderResource.newDraft(today: .now)
        #expect(draft == ReminderDraft(message: "", day: CalendarDay(.now, in: .current), recurrence: .once,
                                       byMail: true, countsFromCompletion: true))
        #expect(!ReminderResource.problems(draft).isEmpty, "an empty message can't be saved")
    }

    @Test func blankOrTooLongMessagesCannotBeSaved() {
        func draft(_ message: String) -> ReminderDraft {
            ReminderDraft(message: message, day: today, recurrence: .once, byMail: false, countsFromCompletion: true)
        }
        #expect(!ReminderResource.problems(draft(" \n")).isEmpty)
        #expect(ReminderResource.problems(draft(String(repeating: "é", count: 500))).isEmpty)
        #expect(!ReminderResource.problems(draft(String(repeating: "é", count: 501))).isEmpty)
    }

    @Test func aCompletionMovesOnlyTheDayEitherWay() throws {
        let seen = try #require(ReminderResource.parse(jsonObject(weekly())))
        func moved(_ extra: [String: Any]) throws -> OwnedReminder {
            try #require(ReminderResource.parse(jsonObject(weekly(extra))))
        }
        #expect(ReminderResource.isCompletion(of: seen, try moved(["remind_at": "2026-12-15T00:00:00Z"])))
        #expect(ReminderResource.isCompletion(of: seen, try moved(["remind_at": "2026-11-20T00:00:00Z"])),
                "counting from completion can move a reminder earlier")
        #expect(!ReminderResource.isCompletion(of: seen, seen), "an unmoved day is no completion")
        #expect(!ReminderResource.isCompletion(of: seen, try moved(["remind_at": "2026-12-15T00:00:00Z",
                                                                     "message": "Call Ann back"])))
        #expect(!ReminderResource.isCompletion(of: seen, try moved(["remind_at": "2026-12-15T00:00:00Z",
                                                                     "by_mail": false])))
        #expect(!ReminderResource.isCompletion(of: seen, try moved(["remind_at": "2026-12-15T00:00:00Z",
                                                                     "contact_id": 4])))
    }
}

@Suite struct ReminderUpdateTests {
    @Test func flagsTurnedOffGoAsFalseAndUnknownKeysGoBackUnchanged() async throws {
        let server = ReminderServer(reminders: [weekly(["reoccur_from_completion": true])])
        let client = server.client()
        let base = try await client.fetch(ReminderResource.self, 7)
        var draft = ReminderResource.draft(of: base.value)
        draft.message = "Call Ann about the trip"
        draft.byMail = false
        draft.countsFromCompletion = false

        let saved = try await client.update(base, to: draft)

        let put = try #require(server.requests.last)
        #expect(put.httpMethod == "PUT")
        #expect(StubServer.path(put) == "/api/v1/reminders/7")
        var expected = jsonObject(weekly(["reoccur_from_completion": true]))
        expected["contact"] = nil
        expected["message"] = .string("Call Ann about the trip")
        expected["by_mail"] = .bool(false)
        expected["reoccur_from_completion"] = .bool(false)
        #expect(ReminderServer.body(put) == expected)
        #expect(ReminderResource.draft(of: saved.value) == draft)
        #expect(server.reminder(7)?["by_mail"] == .bool(false))
    }

    @Test func aRecurrenceTheAppDoesNotKnowSurvivesAMessageEdit() async throws {
        let server = ReminderServer(reminders: [weekly(["recurrence": "fortnightly"])])
        let client = server.client()
        let base = try await client.fetch(ReminderResource.self, 7)
        var draft = ReminderResource.draft(of: base.value)
        draft.message = "New"

        let saved = try await client.update(base, to: draft)

        #expect(ReminderServer.body(try #require(server.requests.last))["recurrence"] == .string("fortnightly"))
        #expect(saved.value.reminder.recurrence == .other("fortnightly"))
    }

    @Test func aChangedDaySendsThatDayAtMidnightUTC() async throws {
        let server = ReminderServer(reminders: [weekly()])
        let client = server.client()
        let base = try await client.fetch(ReminderResource.self, 7)
        var draft = ReminderResource.draft(of: base.value)
        draft.day = CalendarDay(2027, 1, 4)

        _ = try await client.update(base, to: draft)

        let body = ReminderServer.body(try #require(server.requests.last))
        #expect(body["remind_at"] == .string("2027-01-04T00:00:00Z"))
    }
}

@Suite struct ReminderCreateTests {
    private let draft = ReminderDraft(message: "Send the photos", day: CalendarDay(2026, 12, 20), recurrence: .monthly,
                                      byMail: false, countsFromCompletion: false)

    @Test func postsEveryUserFieldAndTheContact() async throws {
        let server = ReminderServer(reminders: [])

        let created = try await server.client().create(ReminderResource.self, draft, in: alice, knownKeys: [],
                                                       checkFirst: false)

        #expect(methods(server) == ["POST /api/v1/contacts/3/reminders"])
        #expect(ReminderServer.body(server.requests[0]) == [
            "message": .string("Send the photos"), "remind_at": .string("2026-12-20T00:00:00Z"),
            "recurrence": .string("monthly"), "by_mail": .bool(false), "reoccur_from_completion": .bool(false),
            "contact_id": .integer(3),
        ])
        #expect(created.value.contact == alice)
        #expect(ReminderResource.draft(of: created.value) == draft)
    }

    @Test func aTimedOutPostThatLandedIsFoundInTheContactsListWithoutPostingAgain() async throws {
        let server = ReminderServer(reminders: [weekly()]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }

        let found = try await server.client().create(ReminderResource.self, draft, in: alice, knownKeys: [7],
                                                     checkFirst: false)

        #expect(found.key == 101)
        #expect(methods(server) == ["POST /api/v1/contacts/3/reminders", "GET /api/v1/contacts/3/reminders"])
    }
}

@Suite struct ReminderCompleteTests {
    @Test func completingAOnceReminderDeletesIt() async throws {
        let server = ReminderServer(reminders: [weekly(), once()], contacts: [3], today: today)
        let snapshot = try await server.client().snapshot()
        let seen = try #require(ReminderResource.seen(8, in: snapshot))
        let start = server.requests.count

        let change = try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)

        #expect(change == .deleted(seen))
        #expect(methods(server, after: start) == ["GET /api/v1/reminders/8", "POST /api/v1/reminders/8/complete"])
        #expect(server.reminder(8) == nil)
        let patched = try #require(ReminderResource.patch(snapshot, change))
        #expect(patched.directory.page(for: alice)?.person.details.reminders.reminders.map(\.id) == [7])
    }

    @Test func completingAWeeklyReminderMovesItToTheRepliedDay() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], today: today)
        let seen = try await seen(7, on: server)
        let start = server.requests.count

        let change = try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)

        #expect(day(change) == CalendarDay(2026, 12, 15), "the next fixed date after today")
        #expect(methods(server, after: start) == ["GET /api/v1/reminders/7", "POST /api/v1/reminders/7/complete"])
    }

    @Test func aReminderSentByMailSinceTheRowLoadedStillCompletes() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], today: today)
        let seen = try await seen(7, on: server)
        server.edit(7) { reminder in
            reminder["email_sent"] = .bool(true)
            reminder["last_sent"] = .string("2026-12-11T08:00:00Z")
        }

        let change = try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)

        #expect(day(change) == CalendarDay(2026, 12, 15))
        #expect(server.posts == ["/api/v1/reminders/7/complete"])
    }

    @Test func aReminderCompletedElsewhereIsNotCompletedAgain() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], today: today)
        let client = server.client()
        let seen = try await seen(7, on: server)
        server.edit(7) { $0["remind_at"] = .string("2026-12-15T00:00:00Z") }
        let latest = try await client.fetch(ReminderResource.self, 7)

        await #expect(throws: Failure.changedOnServer(latest)) { try await client.complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false) }
        #expect(server.posts.isEmpty)
    }

    @Test func aReminderDeletedElsewhereIsGone() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], today: today)
        let seen = try await seen(7, on: server)
        server.remove(7)

        await #expect(throws: Failure.gone) { try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false) }
        #expect(server.posts.isEmpty)
    }

    @Test(arguments: [UInt(7), 8])
    func aCompletionThatLandedBeforeATimeOutSucceedsOnTryAgainWithoutPostingAgain(id: UInt) async throws {
        let server = ReminderServer(reminders: [weekly(), once()], contacts: [3], today: today) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }
        let client = server.client()
        let seen = try await seen(id, on: server)

        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) {
            try await client.complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)
        }
        let change = try await client.complete(ReminderResource.self, seen, missing: [], mayHaveLanded: true)

        if id == 8 {
            #expect(change == .deleted(seen))
        } else {
            #expect(day(change) == CalendarDay(2026, 12, 15))
        }
        #expect(server.posts.count == 1)
    }

    @Test func aCompletionThatDidNotLandIsPostedAgainOnTryAgain() async throws {
        let down = Mutex(true)
        let server = ReminderServer(reminders: [weekly()], contacts: [3], today: today) { request, meerkat in
            if request.httpMethod == "POST", down.withLock({ $0 }) { throw URLError(.timedOut) }
            return try meerkat(request)
        }
        let client = server.client()
        let seen = try await seen(7, on: server)

        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) {
            try await client.complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)
        }
        down.withLock { $0 = false }
        let change = try await client.complete(ReminderResource.self, seen, missing: [], mayHaveLanded: true)

        #expect(day(change) == CalendarDay(2026, 12, 15))
        #expect(server.posts.count == 2)
    }

    @Test func aReplyWithoutTheReminderIsSettledByAnotherGET() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], today: today) { request, meerkat in
            let reply = try meerkat(request)
            guard request.httpMethod == "POST" else { return reply }
            return .init(status: 200, body: Fixture.json(["message": "Reminder completed successfully"]))
        }
        let seen = try await seen(7, on: server)
        let start = server.requests.count

        let change = try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)

        #expect(day(change) == CalendarDay(2026, 12, 15))
        #expect(methods(server, after: start) == ["GET /api/v1/reminders/7", "POST /api/v1/reminders/7/complete",
                                                  "GET /api/v1/reminders/7"])
    }

    @Test func meerkat17MovesAReminderThatCountsFromCompletion() async throws {
        let server = ReminderServer(reminders: [weekly(["reoccur_from_completion": true])], contacts: [3],
                                    release: .v1_7, today: today)
        let seen = try await seen(7, on: server)
        let start = server.requests.count

        let change = try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)

        #expect(day(change) == CalendarDay(2026, 12, 18), "a week after the completion day")
        #expect(methods(server, after: start).count == 2, "the reply carries the reminder")
    }
}

/// Meerkat 1.5.0 to 1.7.x leave a repeating reminder on fixed dates stuck when it is completed.
@Suite struct ReminderCompletionGateTests {
    @Test func onlyAFixedDateRepeatIsRefusedBefore18() throws {
        func value(_ recurrence: String, fromCompletion: Bool) throws -> OwnedReminder {
            try #require(ReminderResource.parse(jsonObject(weekly(["recurrence": recurrence,
                                                                   "reoccur_from_completion": fromCompletion]))))
        }
        let before18 = ServerFeature.addedIn1_8
        #expect(!ReminderResource.canComplete(try value("weekly", fromCompletion: false), missing: before18))
        #expect(!ReminderResource.canComplete(try value("yearly", fromCompletion: false), missing: before18))
        #expect(ReminderResource.canComplete(try value("weekly", fromCompletion: true), missing: before18))
        #expect(ReminderResource.canComplete(try value("once", fromCompletion: false), missing: before18))
        #expect(ReminderResource.canComplete(try value("weekly", fromCompletion: false), missing: []))
    }

    @Test func theWriteLayerPostsNothingWhereTheServerWouldLeaveItStuck() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], release: .v1_7, today: today)
        let seen = try await seen(7, on: server)

        await #expect(throws: Failure.self) {
            try await server.client().complete(ReminderResource.self, seen, missing: ServerFeature.addedIn1_8,
                                               mayHaveLanded: false)
        }
        #expect(server.posts.isEmpty)
        #expect(server.reminder(7)?["completed"] == .bool(false))
    }

    /// What the gate hides: the stub's 1.7 marks it completed and keeps its day.
    @Test func meerkat17LeavesAFixedDateRepeatStuck() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3], release: .v1_7, today: today)
        let seen = try await seen(7, on: server)

        let change = try await server.client().complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)

        #expect(day(change) == CalendarDay(2026, 12, 1))
        #expect(server.reminder(7)?["completed"] == .bool(true))
    }
}

/// The local patch after a write gives what a refresh would download after it.
@Suite struct ReminderPatchTests {
    @Test func patchedSnapshotEqualsTheNextDownload() async throws {
        let server = ReminderServer(reminders: [weekly(), once()], contacts: [3, 4], today: today)
        let client = server.client()
        var snapshot = try await client.snapshot()

        func check(_ change: RecordChange<OwnedReminder>, _ step: Comment) async throws {
            snapshot = try #require(ReminderResource.patch(snapshot, change))
            let downloaded = try await client.snapshot()
            #expect(snapshot.directory.people == downloaded.directory.people, step)
        }

        let opened = try await client.fetch(ReminderResource.self, 7)
        var draft = ReminderResource.draft(of: opened.value)
        draft.message = "Edited"
        draft.countsFromCompletion = true
        try await check(.saved(try await client.update(opened, to: draft).value), "edit")

        let created = try await client.create(
            ReminderResource.self,
            ReminderDraft(message: "New", day: CalendarDay(2026, 12, 24), recurrence: .yearly, byMail: true,
                          countsFromCompletion: false),
            in: ContactID(rawValue: 4), knownKeys: [], checkFirst: false)
        try await check(.saved(created.value), "create")

        func complete(_ id: UInt) async throws -> RecordChange<OwnedReminder> {
            let seen = try #require(ReminderResource.seen(id, in: snapshot))
            return try await client.complete(ReminderResource.self, seen, missing: [], mayHaveLanded: false)
        }
        let completed = try await complete(7)
        try await check(completed, "complete a weekly reminder")
        try await check(completed, "the same patch again")
        try await check(try await complete(8), "complete a once reminder")

        let doomed = try await client.fetch(ReminderResource.self, created.key)
        try await client.delete(doomed)
        try await check(.deleted(doomed.value), "delete")
        try await check(.deleted(doomed.value), "the same delete again")
    }

    @Test func aReminderNowOnAnotherContactNeedsARefresh() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3, 4])
        let snapshot = try await server.client().snapshot()
        let moved = try #require(ReminderResource.parse(jsonObject(weekly(["contact_id": 4]))))
        #expect(ReminderResource.patch(snapshot, .saved(moved)) == nil)
    }
}
