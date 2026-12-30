import Foundation
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<GiftResource>

private let alice = ContactID(rawValue: 3)
private let bob = ContactID(rawValue: 4)
private let carol = ContactID(rawValue: 5)
private let people = [3: "Alice", 4: "Bob", 5: "Carol"]

/// Gift 7 for Alice and Bob, with a key this app doesn't know.
private func tea(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.gift(7, "Tea", date: "2026-06", description: "Green", url: "https://example.org/tea", for: [3, 4])
        .merging(["future": ["x": 1]]) { $1 }
        .merging(extra) { $1 }
}

private func methods(_ server: GiftServer) -> [String] {
    server.requests.map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

private func opened(_ server: GiftServer) async throws -> (MeerkatClient, ServerCopy<GiftResource>, GiftDraft) {
    let client = server.client()
    let base = try await client.fetch(GiftResource.self, 7)
    return (client, base, GiftResource.draft(of: base.value))
}

@Suite struct GiftResourceTests {
    @Test func parsesEveryUserFieldAndTheContacts() throws {
        let gift = try #require(GiftResource.parse(jsonObject(tea())))
        #expect(gift == Gift(id: 7, title: "Tea", description: "Green", url: "https://example.org/tea", status: .idea,
                             date: .month(year: 2026, month: 6), contacts: [alice, bob]))
        #expect(GiftResource.parse(jsonObject(tea(["contacts": [["firstname": "No ID"]]]))) == nil)
        #expect(GiftResource.parse(jsonObject(tea(["status": "wished"])))?.status == .other("wished"))
    }

    @Test func aNewGiftIsAnIdeaWithNoDateForThePagesContact() {
        let draft = GiftResource.newDraft(in: alice, today: .now)
        #expect(draft == GiftDraft(title: "", description: "", url: "", status: .idea, date: nil, contacts: [alice]))
        #expect(GiftResource.problems(draft) == ["Give the gift a title."])
    }

    @Test func problemsFollowTheFormAndCountScalarsAfterTheTrimThatMeerkatDoes() {
        let fine = GiftDraft(title: " " + String(repeating: "é", count: 200) + "\n", description: String(repeating: "é", count: 2000),
                             url: " " + String(repeating: "é", count: 2000), status: .idea, date: nil, contacts: [alice])
        #expect(GiftResource.problems(fine).isEmpty)
        let bad = GiftDraft(title: fine.title + "é", description: fine.description + "é", url: fine.url + "é",
                            status: .idea, date: nil, contacts: [])
        #expect(GiftResource.problems(bad) == [
            "A title can hold up to 200 characters.", "The notes can hold up to 2,000 characters.",
            "A link can hold up to 2,000 characters.", "Choose at least one person.",
        ])
    }

    /// The rule of Meerkat's web app (useGifts.ts, v2.0.1).
    @Test(arguments: [
        ("2026-12-29", "2026-12-29"), ("2026-06-01", "2026-06-01"), ("2026-12-30", "2026-12-29"),
        ("2026-06", "2026-12-29"), ("2020", "2026-12-29"), ("", "2026-12-29"),
    ])
    func markingAsGivenKeepsOnlyAPlannedDayThatHasCome(_ planned: String, _ given: String) {
        var draft = GiftDraft(title: "Tea", description: "", url: "", status: .idea, date: PeriodDate(meerkat: planned),
                              contacts: [alice])
        draft.markGiven(today: CalendarDay(2026, 12, 29))
        #expect(draft.status == .given)
        #expect(draft.date?.meerkatString == given)
    }

    @Test func theCheckReadsThePagesContactWhileTheDraftKeepsIt() {
        var draft = GiftResource.newDraft(in: bob, today: .now)
        draft.contacts = [carol, bob]
        #expect(GiftResource.list(for: draft, in: bob).path == "contacts/4/gifts")
        draft.contacts = [carol, alice]
        #expect(GiftResource.list(for: draft, in: bob).path == "contacts/3/gifts", "the smallest id otherwise")
    }

    @Test func thePatchMovesTheGiftBetweenPagesAndIsIdempotent() throws {
        func gift(_ title: String, for contacts: Set<ContactID>) -> Gift {
            Gift(id: 7, title: title, description: "", url: "", status: .idea, date: nil, contacts: contacts)
        }
        let snapshot = Sample.snapshot(Directory(people: people.map { Sample.person(UInt($0), $1) }, rows: [],
                                                 gifts: [gift("Tea", for: [alice, bob])]))
        let moved = gift("Coffee", for: [alice, carol])

        let once = try #require(GiftResource.patch(snapshot, .saved(moved)))
        let twice = try #require(GiftResource.patch(once, .saved(moved)))

        for patched in [once, twice] {
            #expect(patched.directory.gifts == [moved])
            #expect(patched.directory.page(for: bob)?.gifts.isEmpty == true)
            #expect(patched.directory.page(for: carol)?.gifts.map(\.gift) == [moved])
        }
        let deleted = try #require(GiftResource.patch(twice, .deleted(moved)))
        #expect(deleted.directory.gifts.isEmpty)
        #expect(GiftResource.patch(deleted, .deleted(moved))?.directory.gifts.isEmpty == true)
    }
}

@Suite struct GiftUpdateTests {
    @Test func aTitleEditSendsTheServersOwnKeysAndTheContactsThatMeerkatRequires() async throws {
        let server = GiftServer(gifts: [tea()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.title = " Coffee\n"

        let saved = try await client.update(base, to: draft)

        #expect(methods(server) == ["GET /api/v1/gifts/7", "GET /api/v1/gifts/7", "PUT /api/v1/gifts/7"],
                "the bare PUT reply is read with no extra GET")
        var expected = jsonObject(tea())
        expected["contacts"] = nil
        expected["title"] = .string("Coffee")
        expected["contact_ids"] = .array([.integer(3), .integer(4)])
        #expect(GiftServer.body(try #require(server.requests.last)) == expected, "`future` too")
        #expect(saved.value.title == "Coffee")
        #expect(saved.value.contacts == [alice, bob])
    }

    @Test func aSaveWithNoChangeSendsNothing() async throws {
        let server = GiftServer(gifts: [tea()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.title = "Tea "
        _ = try await client.update(base, to: draft)
        #expect(server.writes.isEmpty)
    }

    @Test func everyOtherFieldAndTheContactsChange() async throws {
        let server = GiftServer(gifts: [tea()], contacts: people)
        let (client, base, _) = try await opened(server)
        let draft = GiftDraft(title: "Tea", description: "", url: "example.org", status: .received,
                              date: .day(year: 2026, month: 12, day: 24), contacts: [bob, carol])

        let saved = try await client.update(base, to: draft)

        #expect(GiftResource.draft(of: saved.value) == draft)
        #expect(server.contacts(7) == [4, 5])
        #expect(server.gift(7)?["date"] == .string("2026-12-24"))
    }

    @Test func aClearedDateIsSentEmpty() async throws {
        let server = GiftServer(gifts: [tea()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.date = nil
        _ = try await client.update(base, to: draft)
        #expect(server.gift(7)?["date"] == .string(""))
    }

    @Test func anUntouchedDateIsNotAnEdit() throws {
        let base = GiftResource.draft(of: try #require(GiftResource.parse(jsonObject(tea(["date": "someday"])))))
        #expect(base.date == nil)
        var draft = base
        draft.title = "Coffee"
        #expect(Set(GiftResource.edits(draft, from: base).keys) == ["title", "contact_ids"])
    }

    @Test func aContactAddedSinceItOpenedIsAConflictAndARenameIsNot() async throws {
        let server = GiftServer(gifts: [tea()], contacts: people)
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.title = "Coffee"
        server.rename(3, to: "Alicia")
        let renamed = try await client.update(base, to: draft)
        #expect(renamed.value.title == "Coffee")

        server.edit(7) { $0["contacts"] = .array([.object(["ID": .integer(3)])]) }
        draft.title = "Cocoa"
        let latest = try await client.fetch(GiftResource.self, 7)
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(renamed, to: draft) }
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.delete(renamed) }
        #expect(server.writes == ["PUT /api/v1/gifts/7"])
    }

    @Test func aTimedOutPutThatLandedIsNotSentAgain() async throws {
        let server = GiftServer(gifts: [tea()], contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "PUT" { throw URLError(.timedOut) }
            return reply
        }
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.contacts = [alice, carol]
        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) { try await client.update(base, to: draft) }

        let saved = try await client.update(base, to: draft)

        #expect(saved.value.contacts == [alice, carol])
        #expect(server.writes == ["PUT /api/v1/gifts/7"])
    }
}

@Suite struct GiftCreateTests {
    private let new = GiftDraft(title: "  Boat ", description: " \"Big\" ", url: " example.org\n", status: .given,
                                date: .year(2026), contacts: [bob, alice])

    @Test func postsEveryFieldWithTheTitleAndTheLinkTrimmed() async throws {
        let server = GiftServer(gifts: [], contacts: people)

        let created = try await server.client().create(GiftResource.self, new, in: alice, knownKeys: [])

        #expect(methods(server) == ["POST /api/v1/gifts"], "the bare reply is read with no extra GET")
        #expect(GiftServer.body(server.requests[0]) == [
            "title": .string("Boat"), "description": .string(" \"Big\" "), "url": .string("example.org"),
            "status": .string("given"), "date": .string("2026"), "contact_ids": .array([.integer(3), .integer(4)]),
        ])
        #expect(created.key == 101)
    }

    @Test func aTimedOutPostThatLandedIsFoundInAContactsListWithoutPostingAgain() async throws {
        let twin = Fixture.gift(8, "Boat", status: "given", date: "2026", description: " \"Big\" ", url: "example.org", for: [3, 4])
        let server = GiftServer(gifts: [twin], contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }

        let found = try await server.client().create(GiftResource.self, new, in: alice, knownKeys: [8])

        #expect(found.key == 101)
        #expect(methods(server) == ["POST /api/v1/gifts", "GET /api/v1/contacts/3/gifts"])
    }

    @Test func anUnknownContactIsGoneAndStoresNothing() async throws {
        let server = GiftServer(gifts: [], contacts: people)
        var draft = new
        draft.contacts.insert(ContactID(rawValue: 99))
        await #expect(throws: Failure.gone) {
            try await server.client().create(GiftResource.self, draft, in: alice, knownKeys: [])
        }
        #expect(server.gift(101) == nil)
    }
}

@Suite @MainActor struct GiftEditorTests {
    @Test func addingSharingMarkingAndDeletingAGiftShowsOnThePagesAndSurvivesARefresh() async throws {
        let server = GiftServer(gifts: [Fixture.gift(8, "Boat", status: "received", date: "2020", for: [3])], contacts: people)
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        func shown(_ contact: ContactID = alice) -> [String]? {
            model.directory.page(for: contact)?.gifts.map { "\($0.gift.title) \($0.gift.status.label) \($0.people.map(\.firstName))" }
        }
        #expect(shown() == ["Boat Received []"])

        let adding = try #require(model.editor(EditTarget<GiftResource>.new(in: alice)))
        #expect(!adding.hasChanges, "the chosen page contact is not a change")
        adding.draft.title = "Tea"
        adding.draft.description = "Green, \"no\" dust\n=== REMINDERS ==="
        adding.draft.contacts.insert(bob)
        await adding.save()

        #expect(adding.phase == .finished)
        let saved = try #require(adding.savedKey)
        #expect(shown() == ["Tea Idea [\"Bob\"]", "Boat Received []"])
        #expect(shown(bob) == ["Tea Idea [\"Alice\"]"])

        let editing = try #require(model.editor(EditTarget<GiftResource>.existing(saved)))
        await editing.open()
        editing.draft.markGiven(today: CalendarDay(2026, 12, 29))
        editing.draft.contacts.remove(bob)
        await editing.save()

        #expect(shown() == ["Tea Given []", "Boat Received []"])
        #expect(shown(bob) == [])
        let patched = model.directory.gifts
        await model.refresh()
        #expect(model.refreshError == nil)
        #expect(model.directory.gifts == patched)

        let deleting = try #require(model.editor(EditTarget<GiftResource>.existing(saved)))
        await deleting.open()
        await deleting.delete()

        #expect(shown() == ["Boat Received []"])
        #expect(server.gift(saved) == nil)
    }
}
