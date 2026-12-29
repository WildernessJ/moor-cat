import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<RelationshipResource>

private let alice = ContactID(rawValue: 3)
private let bob = ContactID(rawValue: 4)
private let carol = ContactID(rawValue: 5)
private let people = [3: "Alice", 4: "Bob", 5: "Carol"]

/// Alice's unlinked child Dana, with a key this app doesn't know.
private func dana(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.relationship(7, owner: 3, type: "Child", name: "Dana", birthday: "2015-04-02", gender: "female")
        .merging(["future": ["x": 1]]) { $1 }
        .merging(extra) { $1 }
}

/// Alice's spouse, linked to Bob.
private func spouse() -> [String: Any] {
    Fixture.relationship(8, owner: 3, type: "Spouse", name: "Bob Smith", linked: 4).merging(["future": "kept"]) { $1 }
}

/// Dana, the spouse, and Bob's own friend Eve in another list.
private func rows() -> [[String: Any]] {
    [dana(), spouse(), Fixture.relationship(9, owner: 4, type: "Friend", name: "Eve")]
}

private func key(_ id: UInt, of owner: ContactID = alice) -> RelationshipKey { RelationshipKey(owner: owner, id: id) }

private func person(_ id: Int, nickname: String = "") -> Person {
    Person(id: ContactID(rawValue: UInt(id)), firstName: people[id]!, lastName: "Smith", nickname: nickname, birthday: nil,
           isArchived: false, thumbnail: .none, photo: nil, details: ContactDetails())
}

private func methods(_ server: RelationshipServer, after start: Int = 0) -> [String] {
    server.requests.dropFirst(start).map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

private func opened(_ server: RelationshipServer, _ id: UInt)
    async throws -> (MeerkatClient, ServerCopy<RelationshipResource>, RelationshipDraft) {
    let client = server.client()
    let base = try await client.fetch(RelationshipResource.self, key(id))
    return (client, base, RelationshipResource.draft(of: base.value))
}

@Suite struct RelationshipResourceTests {
    @Test func parsesEveryUserFieldAndTheLink() throws {
        var record = jsonObject(spouse())
        record["related_contact"] = .object(jsonObject(Fixture.contact(4, "Bob", relationships: nil)))
        let value = try #require(RelationshipResource.parse(record))
        #expect(RelationshipResource.draft(of: value) == RelationshipDraft(
            label: "Spouse", linked: bob, name: "Bob Smith", gender: "", birthday: nil))
        #expect(RelationshipResource.key(of: value) == key(8))

        record["related_contact_id"] = .integer(0)
        #expect(RelationshipResource.parse(record)?.linked == nil)
        record["related_contact_id"] = .null
        #expect(RelationshipResource.parse(record)?.linked == nil)
        record["birthday"] = .string("--02-29")
        #expect(RelationshipResource.parse(record)?.birthday == PartialDate(meerkat: "--02-29"))
        record["birthday"] = .string("2023-02-30")
        #expect(RelationshipResource.parse(record)?.birthday == nil, "not a real day; the contact page shows none")
        record["name"] = nil
        #expect(RelationshipResource.parse(record) == nil)
    }

    @Test func linkingTakesTheContactsNameAndDropsTheRowsOwnGenderAndBirthday() {
        var draft = RelationshipDraft(label: "Child", linked: nil, name: "Dana", gender: "female",
                                      birthday: PartialDate(meerkat: "2015-04-02"))
        draft.link(to: person(4, nickname: "Bobby"))
        #expect(draft == RelationshipDraft(label: "Child", linked: bob, name: "Bob Smith", gender: "", birthday: nil),
                "the web UI's name: first and last, no nickname")
    }

    @Test func linkingAndUnlinkingKeepTheDates() {
        let period = Period(start: .year(2010), end: .ended(.month(year: 2018, month: 6)))
        var draft = RelationshipDraft(label: "Friend", linked: nil, name: "Dana", gender: "", birthday: nil, period: period)
        draft.link(to: person(4))
        #expect(draft.period == period)
        draft.linked = nil
        #expect(draft.period == period)
    }

    @Test(arguments: [
        ("2018", "2017", false), ("2018", "2018", true), ("2018-06", "2018", true), ("2018-06-15", "2018-06", true),
        ("2018-07", "2018-06", false), ("", "1990", true), ("2030", "", true), ("2030", "someday", true),
    ])
    func anEndBeforeTheStartIsAProblem(_ start: String, _ end: String, _ isFine: Bool) {
        let draft = RelationshipDraft(label: "Friend", linked: nil, name: "Dana", gender: "", birthday: nil,
                                      period: Period(meerkatStart: start, end: end))
        #expect(RelationshipResource.problems(draft)
            == (isFine ? [] : ["A relationship can’t end before it starts."]))
    }

    @Test func problemsFollowTheFormAndCountScalars() {
        let fine = RelationshipDraft(label: String(repeating: "é", count: 50), linked: nil,
                                     name: String(repeating: "é", count: 100), gender: "", birthday: nil)
        #expect(RelationshipResource.problems(fine).isEmpty)
        var bad = fine
        bad.label += "é"
        bad.name += "é"
        #expect(RelationshipResource.problems(bad) == [
            "A relationship can hold up to 50 characters.", "A name can hold up to 100 characters.",
        ])
        #expect(RelationshipResource.problems(RelationshipResource.newDraft(today: .now)) == [
            "Choose or type a relationship.", "Give the person a name.",
        ])
    }

    @Test func thePatchMovesTheIncomingTieKeepsTheOrderAndIsIdempotent() throws {
        let child = RelationshipRow(id: 7, owner: alice, label: "Child", linked: nil, name: "Dana", birthday: nil)
        let married = RelationshipRow(id: 8, owner: alice, label: "Spouse", linked: bob, name: "Bob Smith", birthday: nil)
        let snapshot = Snapshot(directory: Directory(people: [3, 4, 5].map { person($0) }, rows: [child, married]),
                                journal: Journal([]), fieldSettings: .default, fetchedAt: .now)
        let remarried = RelationshipRow(id: 8, owner: alice, label: "Partner", linked: carol, name: "Carol Smith",
                                        birthday: nil)

        let once = try #require(RelationshipResource.patch(snapshot, .saved(remarried)))
        let twice = try #require(RelationshipResource.patch(once, .saved(remarried)))

        for patched in [once, twice] {
            #expect(patched.directory.page(for: alice)?.outgoing.map(\.label) == ["Child", "Partner"])
            #expect(patched.directory.page(for: bob)?.incoming.isEmpty == true)
            #expect(patched.directory.page(for: carol)?.incoming.map(\.caption) == ["Partner of"])
        }
        let deleted = try #require(RelationshipResource.patch(twice, .deleted(remarried)))
        #expect(deleted.directory.page(for: alice)?.outgoing.map(\.label) == ["Child"])
        #expect(deleted.directory.page(for: carol)?.incoming.isEmpty == true)
        let added = try #require(RelationshipResource.patch(deleted, .saved(married)))
        #expect(added.directory.page(for: alice)?.outgoing.map(\.label) == ["Child", "Spouse"])
    }
}

@Suite struct RelationshipUpdateTests {
    @Test func theFreshReadIsTheRowInItsOwnersList() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)

        let copy = try await server.client().fetch(RelationshipResource.self, key(8))

        #expect(methods(server) == ["GET /api/v1/contacts/3/relationships"])
        #expect(copy.value.label == "Spouse")
        #expect(copy.value.linked == bob)
    }

    @Test func aLabelEditSendsTheServersOwnKeysButNeverTheLinkedContact() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, fresh) = try await opened(server, 8)
        var draft = fresh
        draft.label = "Partner"

        let saved = try await client.update(base, to: draft)

        #expect(methods(server) == [
            "GET /api/v1/contacts/3/relationships", "GET /api/v1/contacts/3/relationships",
            "PUT /api/v1/contacts/3/relationships/8",
        ], "the bare PUT reply is read with no extra GET")
        var expected = jsonObject(spouse())
        expected["type"] = .string("Partner")
        #expect(RelationshipServer.body(try #require(server.requests.last)) == expected,
                "every stored key, `future` too, and no related_contact")
        #expect(RelationshipResource.draft(of: saved.value) == draft)
    }

    @Test func linkingSendsTheContactsNameWithNoGenderOrBirthday() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        var draft = fresh
        draft.link(to: person(4))

        let saved = try await client.update(base, to: draft)

        let body = RelationshipServer.body(try #require(server.requests.last))
        #expect(body["related_contact_id"] == .integer(4))
        #expect(body["name"] == .string("Bob Smith"))
        #expect(body["gender"] == .string(""))
        #expect(body["birthday"] == .string(""))
        #expect(body["type"] == .string("Child"))
        #expect(saved.value.linked == bob)
        #expect(server.row(7)?["related_contact_id"] == .integer(4))
    }

    @Test func unlinkingSendsNullAndKeepsTheName() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, fresh) = try await opened(server, 8)
        var draft = fresh
        draft.linked = nil

        let saved = try await client.update(base, to: draft)

        let body = RelationshipServer.body(try #require(server.requests.last))
        #expect(body["related_contact_id"] == .null)
        #expect(body["name"] == .string("Bob Smith"))
        #expect(saved.value.linked == nil)
        #expect(server.row(8)?["related_contact_id"] == .null)
    }

    @Test func aBirthdayThatIsNoDayGoesBackAsTheServerSentIt() async throws {
        let server = RelationshipServer(rows: [dana(["birthday": "2023-02-30"])], contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        var draft = fresh
        draft.label = "Daughter"

        _ = try await client.update(base, to: draft)

        #expect(RelationshipServer.body(try #require(server.requests.last))["birthday"] == .string("2023-02-30"))
        #expect(server.row(7)?["birthday"] == .string("2023-02-30"))
    }

    @Test func datesAreSetChangedAndTakenAwayInMeerkatsForm() async throws {
        let server = RelationshipServer(rows: [dana(["start_date": "2010", "end_date": ""])], contacts: people, release: .v2)
        let (client, base, fresh) = try await opened(server, 7)
        #expect(fresh.period == Period(start: .year(2010), end: .current))
        var draft = fresh
        draft.period = Period(start: .month(year: 2012, month: 3), end: .ended(.day(year: 2018, month: 6, day: 5)))

        let saved = try await client.update(base, to: draft)

        #expect(server.row(7)?["start_date"] == .string("2012-03"))
        #expect(server.row(7)?["end_date"] == .string("2018-06-05"))
        #expect(saved.value.period == draft.period)

        draft.period = .undated
        _ = try await client.update(saved, to: draft)
        #expect(server.row(7)?["start_date"] == .string(""))
        #expect(server.row(7)?["end_date"] == .string(""))
    }

    /// The validator refuses such an end, so the app must neither ask for another nor send its own.
    @Test func anEndThatIsNoDateNeitherBlocksSaveNorChanges() async throws {
        let server = RelationshipServer(rows: [dana(["start_date": "2010", "end_date": "someday"])], contacts: people,
                                        release: .v2)
        let (client, base, fresh) = try await opened(server, 7)
        #expect(RelationshipResource.problems(fresh).isEmpty)
        var draft = fresh
        draft.label = "Daughter"
        #expect(RelationshipResource.edits(draft, from: fresh) == ["type": .string("Daughter")])

        let saved = try await client.update(base, to: draft)
        #expect(server.row(7)?["end_date"] == .string("someday"))

        draft.period.end = .current
        _ = try await client.update(saved, to: draft)
        #expect(server.row(7)?["end_date"] == .string(""))
    }

    @Test func aRowTouchedSinceItOpenedIsAConflict() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        var draft = fresh
        server.edit(7) { _ in }
        draft.name = "Dana Smith"

        let latest = try await client.fetch(RelationshipResource.self, key(7))
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(base, to: draft) }
        #expect(server.writes.isEmpty)
    }

    @Test func aRenamedLinkedContactIsNotAConflict() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, fresh) = try await opened(server, 8)
        var draft = fresh
        server.rename(4, to: "Robert")
        draft.label = "Partner"

        _ = try await client.update(base, to: draft)

        #expect(server.row(8)?["type"] == .string("Partner"))
    }

    @Test func aRowGoneFromTheListIsGone() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        var draft = fresh
        server.remove(7)
        draft.label = "Daughter"

        await #expect(throws: Failure.gone) { try await client.update(base, to: draft) }
        #expect(server.writes.isEmpty)
    }
}

@Suite struct RelationshipCreateTests {
    private let draft = RelationshipDraft(label: "Friend", linked: nil, name: "Frank", gender: "male",
                                          birthday: PartialDate(meerkat: "--06-01"))

    @Test func postsEveryInputFieldAndReadsTheWrappedReply() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)

        let created = try await server.client().create(RelationshipResource.self, draft, in: alice, knownKeys: [])

        #expect(methods(server) == ["POST /api/v1/contacts/3/relationships"])
        #expect(RelationshipServer.body(server.requests[0]) == [
            "type": .string("Friend"), "name": .string("Frank"), "gender": .string("male"),
            "birthday": .string("--06-01"), "related_contact_id": .null,
        ])
        #expect(created.key == key(101))
        #expect(RelationshipResource.draft(of: created.value) == draft)
    }

    @Test func aNewRelationshipCarriesItsDatesAndTheIncomingSideShowsThem() async throws {
        let server = RelationshipServer(rows: [], contacts: people, release: .v2)
        var dated = draft
        dated.linked = bob
        dated.period = Period(start: .year(2010), end: .ended(.year(2018)))

        _ = try await server.client().create(RelationshipResource.self, dated, in: alice, knownKeys: [])

        #expect(RelationshipServer.body(server.requests[0])["start_date"] == .string("2010"))
        #expect(RelationshipServer.body(server.requests[0])["end_date"] == .string("2018"))
        let directory = try await server.client().snapshot().directory
        #expect(directory.page(for: alice)?.outgoing.map(\.period) == [dated.period])
        #expect(directory.page(for: bob)?.incoming.map(\.period) == [dated.period])
    }

    @Test func aTimedOutPostThatLandedIsFoundInTheOwnersListWithoutPostingAgain() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }

        let found = try await server.client().create(RelationshipResource.self, draft, in: alice,
                                                      knownKeys: [key(7), key(8)])

        #expect(found.key == key(101))
        #expect(methods(server) == ["POST /api/v1/contacts/3/relationships", "GET /api/v1/contacts/3/relationships"])
    }

    @Test func anUnknownRelatedContactIsGoneAndStoresNothing() async throws {
        let server = RelationshipServer(rows: [], contacts: people)
        var draft = draft
        draft.linked = ContactID(rawValue: 99)

        await #expect(throws: Failure.gone) {
            try await server.client().create(RelationshipResource.self, draft, in: alice, knownKeys: [])
        }
        #expect(server.row(101) == nil)
    }
}

@Suite struct RelationshipDeleteTests {
    @Test func deleteRemovesTheRow() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, _) = try await opened(server, 7)

        try await client.delete(base)

        #expect(server.writes == ["DELETE /api/v1/contacts/3/relationships/7"])
        #expect(server.row(7) == nil)
    }

    @Test func aRowAlreadyGoneFromTheListIsDeleted() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, _) = try await opened(server, 7)
        server.remove(7)

        try await client.delete(base)

        #expect(server.writes.isEmpty)
    }

    @Test func aRowChangedSinceItOpenedIsNotDeleted() async throws {
        let server = RelationshipServer(rows: rows(), contacts: people)
        let (client, base, _) = try await opened(server, 7)
        server.edit(7) { $0["type"] = .string("Daughter") }

        let latest = try await client.fetch(RelationshipResource.self, key(7))
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.delete(base) }
        #expect(server.row(7) != nil)
    }
}

@Suite @MainActor struct RelationshipEditorTests {
    private func signedIn(_ server: RelationshipServer) async -> AppModel {
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        return model
    }

    @Test func aTieMadeOnOnePageShowsOnTheLinkedContactsPageUntilItIsUnlinkedAndDeleted() async throws {
        let server = RelationshipServer(rows: [], contacts: people)
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<RelationshipResource>.new(in: alice)))
        #expect(!editor.hasChanges)

        editor.draft.label = "Sibling"
        editor.draft.link(to: try #require(model.directory.person(bob)))
        await editor.save()

        #expect(editor.phase == .finished)
        let saved = try #require(editor.savedKey)
        #expect(model.directory.page(for: alice)?.outgoing.map(\.other.displayName) == ["Bob Smith"])
        #expect(model.directory.page(for: bob)?.incoming.map(\.caption) == ["Sibling of"])

        let unlinking = try #require(model.editor(EditTarget<RelationshipResource>.existing(saved)))
        await unlinking.open()
        unlinking.draft.linked = nil
        await unlinking.save()

        #expect(unlinking.phase == .finished)
        #expect(model.directory.page(for: alice)?.outgoing.map(\.other) == [.unlinked(name: "Bob Smith", birthday: nil)])
        #expect(model.directory.page(for: bob)?.incoming.isEmpty == true)

        let deleting = try #require(model.editor(EditTarget<RelationshipResource>.existing(saved)))
        await deleting.open()
        await deleting.delete()

        #expect(deleting.phase == .finished)
        #expect(model.directory.page(for: alice)?.outgoing.isEmpty == true)
        #expect(server.row(saved.id) == nil)
    }
    /// Meerkat's web app splits a typed name the same way.
    @Test func aNewContactStartsFromTheTypedPersonAndABlankOneFromALinkedDraft() {
        var draft = RelationshipDraft(label: "Friend", linked: nil, name: "  Ana Maria  Cruz ", gender: "female",
                                      birthday: PartialDate(meerkat: "--06-01"))
        #expect(draft.newContact == ContactDraft(firstName: "Ana", lastName: "Maria Cruz", gender: "female",
                                                 birthday: PartialDate(meerkat: "--06-01")))
        draft.name = " "
        #expect(draft.newContact.firstName.isEmpty)

        draft.link(to: person(4))
        #expect(draft.newContact == ContactDraft())
    }

    /// #159: the contact lands first, so a relationship that then fails retries alone. The timed-out
    /// POST landed, and the save finds its row.
    @Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut])
    func aFailedRelationshipAfterANewContactRetriesWithoutASecondContact(code: URLError.Code) async throws {
        let failures = Mutex(1)
        let server = RelationshipServer(rows: [], contacts: people) { request, meerkat in
            let isRelationshipPost = request.httpMethod == "POST" && StubServer.path(request).hasSuffix("/relationships")
            let fails = isRelationshipPost && failures.withLock { left in
                defer { left = max(0, left - 1) }
                return left > 0
            }
            if fails && code == .notConnectedToInternet { throw URLError(code) }
            let reply = try meerkat(request)
            if fails { throw URLError(code) }
            return reply
        }
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<RelationshipResource>.new(in: alice)))
        editor.draft.label = "Friend"
        editor.draft.name = "Frank Smith"

        let contact = try #require(model.editor(EditTarget<ContactResource>.new(in: NoParent())))
        contact.draft = editor.draft.newContact
        #expect(contact.canSave, "a filled-in name is enough to save")
        await contact.save()
        let frank = try #require(contact.savedKey)
        editor.draft.link(to: try #require(model.directory.person(frank)))
        await editor.save()
        if code == .notConnectedToInternet {
            #expect(editor.alert == .failed(.unreachable(code), .save))
            #expect(editor.draft.linked == frank, "the form keeps the new contact")
            await editor.retry(.save)
        }

        #expect(editor.phase == .finished)
        #expect(server.writes.filter { $0 == "POST /api/v1/contacts" }.count == 1)
        #expect(model.directory.page(for: alice)?.outgoing.map(\.other.displayName) == ["Frank Smith"])
        #expect(model.directory.page(for: frank)?.incoming.map(\.caption) == ["Friend of"])
    }
}
