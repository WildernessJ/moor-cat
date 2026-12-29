import Foundation
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<LifeEventResource>

private let alice = ContactID(rawValue: 3)
private let people = [3: "Alice", 4: "Bob"]

/// Two events of Alice's, the first with a key this app doesn't know, and Bob's own in another list.
private func events() -> [[String: Any]] {
    [Fixture.lifeEvent(7, owner: 3, date: "2010-06-12", note: "Dinner").merging(["future": ["x": 1]]) { $1 },
     Fixture.lifeEvent(8, owner: 3, type: "Moved", date: "--09-01"),
     Fixture.lifeEvent(9, owner: 4, type: "Graduation")]
}

private func key(_ id: UInt, of contact: ContactID = alice) -> LifeEventKey { LifeEventKey(contact: contact, id: id) }

private func date(_ raw: String) -> PartialDate? { PartialDate(meerkat: raw) }

private func methods(_ server: LifeEventServer) -> [String] {
    server.requests.map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

private func opened(_ server: LifeEventServer, _ id: UInt)
    async throws -> (MeerkatClient, ServerCopy<LifeEventResource>, LifeEventDraft) {
    let client = server.client()
    let base = try await client.fetch(LifeEventResource.self, key(id))
    return (client, base, LifeEventResource.draft(of: base.value))
}

@Suite struct LifeEventResourceTests {
    @Test func aNewEventStartsTodayWithNoType() {
        let draft = LifeEventResource.newDraft(today: CalendarDay(2026, 12, 29).pickerDate)
        #expect(draft == LifeEventDraft(type: "", date: date("2026-12-29"), note: ""))
        #expect(LifeEventResource.problems(draft) == ["Give the life event a type."])
    }

    @Test func limitsCountScalarsAfterTheTrimThatMeerkatDoes() {
        var draft = LifeEventDraft(type: " " + String(repeating: "é", count: 50) + "\n", date: date("--06-12"),
                                   note: String(repeating: "é", count: 1000))
        #expect(LifeEventResource.problems(draft).isEmpty)
        draft.type += "é"
        draft.note += "é"
        #expect(LifeEventResource.problems(draft) == [
            "A type can hold up to 50 characters.", "A note can hold up to 1,000 characters.",
        ])
        draft.type = " \n"
        #expect(LifeEventResource.problems(draft).first == "Give the life event a type.")
    }

    @Test func thePatchPlacesAndRemovesTheEventOnceHoweverOftenItRuns() throws {
        let snapshot = Sample.snapshot(Directory(people: [Sample.person(3, "Alice"), Sample.person(4, "Bob")], rows: []))
        func ids(_ snapshot: Snapshot?, _ contact: ContactID = alice) -> [UInt]? {
            snapshot?.directory.person(contact)?.details.lifeEvents.events.map(\.id)
        }
        func value(_ id: UInt, _ raw: String, contact: ContactID = alice) -> ContactLifeEvent {
            ContactLifeEvent(contact: contact, event: LifeEvent(id: id, type: "Moved", date: date(raw), note: ""))
        }
        var held = snapshot
        for change in [value(1, "2010-06-12"), value(2, "2012-01-01"), value(2, "2012-01-01")] {
            held = try #require(LifeEventResource.patch(held, .saved(change)))
        }
        #expect(ids(held) == [2, 1])
        #expect(ids(held, ContactID(rawValue: 4)) == [])

        let moved = try #require(LifeEventResource.patch(held, .saved(value(2, "--01-01"))))
        #expect(ids(moved) == [1, 2])
        let deleted = try #require(LifeEventResource.patch(moved, .deleted(value(1, "2010-06-12"))))
        #expect(ids(deleted) == [2])
        #expect(ids(LifeEventResource.patch(deleted, .deleted(value(1, "2010-06-12")))) == [2])

        #expect(LifeEventResource.patch(snapshot, .saved(value(4, "2010-06-12", contact: ContactID(rawValue: 99)))) == nil,
                "a contact the snapshot lacks is the refresh's to place")
    }
}

@Suite struct LifeEventUpdateTests {
    @Test func anEditSendsEveryStoredKeyWithTheChangeAndReadsTheWrappedReply() async throws {
        let server = LifeEventServer(events: events(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        #expect(fresh == LifeEventDraft(type: "Anniversary", date: date("2010-06-12"), note: "Dinner"))
        var draft = fresh
        draft.type = " Wedding "
        draft.date = date("--06-12")

        let saved = try await client.update(base, to: draft)

        #expect(methods(server) == [
            "GET /api/v1/contacts/3/life-events", "GET /api/v1/contacts/3/life-events",
            "PUT /api/v1/contacts/3/life-events/7",
        ], "the wrapped PUT reply is read with no extra GET")
        var expected = jsonObject(events()[0])
        expected["type"] = .string("Wedding")
        expected["date"] = .string("--06-12")
        #expect(LifeEventServer.body(try #require(server.requests.last)) == expected, "`future` too")
        #expect(saved.value == ContactLifeEvent(contact: alice, event: LifeEvent(
            id: 7, type: "Wedding", date: date("--06-12"), note: "Dinner")))
    }

    @Test func aDateThatIsNoRealDayGoesBackAsTheServerSentIt() async throws {
        let server = LifeEventServer(events: [Fixture.lifeEvent(7, owner: 3, date: "1990-02-30")], contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        #expect(fresh.date == nil)
        var draft = fresh
        draft.note = "In the registry office"
        #expect(LifeEventResource.problems(draft).isEmpty)

        let saved = try await client.update(base, to: draft)

        #expect(server.event(7)?["date"] == .string("1990-02-30"))
        #expect(server.event(7)?["note"] == .string("In the registry office"))
        #expect(saved.value.event.date == nil)

        draft.date = date("1990-02-28")
        _ = try await client.update(saved, to: draft)
        #expect(server.event(7)?["date"] == .string("1990-02-28"), "the user can still choose a date")
    }

    @Test func anEventChangedSinceItOpenedIsAConflict() async throws {
        let server = LifeEventServer(events: events(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        server.edit(7) { $0["note"] = .string("Lunch") }
        var draft = fresh
        draft.type = "Wedding"

        let latest = try await client.fetch(LifeEventResource.self, key(7))
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(base, to: draft) }
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.delete(base) }
        #expect(server.writes.isEmpty)
    }

    @Test func anEventGoneFromTheListIsGone() async throws {
        let server = LifeEventServer(events: events(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        server.remove(7)
        var draft = fresh
        draft.note = ""

        await #expect(throws: Failure.gone) { try await client.update(base, to: draft) }
        try await client.delete(base)
        #expect(server.writes.isEmpty)
    }
}

@Suite struct LifeEventCreateTests {
    private let new = LifeEventDraft(type: "  First met ", date: PartialDate(meerkat: "--02-29"), note: "At a party")

    @Test func postsTheTrimmedTypeTheDateAndTheNote() async throws {
        let server = LifeEventServer(events: events(), contacts: people)

        let created = try await server.client().create(LifeEventResource.self, new, in: alice, knownKeys: [])

        #expect(methods(server) == ["POST /api/v1/contacts/3/life-events"])
        #expect(LifeEventServer.body(server.requests[0]) == [
            "type": .string("First met"), "date": .string("--02-29"), "note": .string("At a party"),
        ])
        #expect(created.key == key(101))
    }

    @Test func aTimedOutPostThatLandedIsFoundInTheContactsListWithoutPostingAgain() async throws {
        let server = LifeEventServer(events: events(), contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }

        let found = try await server.client().create(LifeEventResource.self, new, in: alice, knownKeys: [key(7), key(8)])

        #expect(found.key == key(101))
        #expect(methods(server) == ["POST /api/v1/contacts/3/life-events", "GET /api/v1/contacts/3/life-events"])
    }
}

@Suite @MainActor struct LifeEventEditorTests {
    @Test func addingEditingAndDeletingAnEventShowsOnTheContactAndSurvivesARefresh() async throws {
        let server = LifeEventServer(events: [Fixture.lifeEvent(8, owner: 3, type: "Moved", date: "2015-01-01")],
                                     contacts: people)
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        func shown() -> [String]? {
            model.directory.person(alice)?.details.lifeEvents.events.map { "\($0.type) \($0.date?.meerkatString ?? "?") \($0.note)" }
        }
        #expect(shown() == ["Moved 2015-01-01 "])

        let adding = try #require(model.editor(EditTarget<LifeEventResource>.new(in: alice)))
        #expect(!adding.canSave)
        adding.draft = LifeEventDraft(type: "Wedding", date: date("2020-05-01"), note: "")
        await adding.save()

        #expect(adding.phase == .finished)
        let saved = try #require(adding.savedKey)
        #expect(shown() == ["Wedding 2020-05-01 ", "Moved 2015-01-01 "])

        let editing = try #require(model.editor(EditTarget<LifeEventResource>.existing(saved)))
        await editing.open()
        editing.draft.date = date("--05-01")
        editing.draft.note = "Cake, \"three\" tiers\nand rain"
        await editing.save()

        let edited = ["Moved 2015-01-01 ", "Wedding --05-01 Cake, \"three\" tiers\nand rain"]
        #expect(shown() == edited)
        await model.refresh()
        #expect(model.refreshError == nil)
        #expect(shown() == edited)

        let deleting = try #require(model.editor(EditTarget<LifeEventResource>.existing(saved)))
        await deleting.open()
        await deleting.delete()

        #expect(shown() == ["Moved 2015-01-01 "])
        #expect(server.event(saved.id) == nil)
    }
}
