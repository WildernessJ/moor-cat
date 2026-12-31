import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)
private let bob = ContactID(rawValue: 4)
private let carol = ContactID(rawValue: 5)
private let connectionLost = MeerkatError.unreachable(.networkConnectionLost)
private let allFields = Set(MeerkatRelease.v2.contactFields)

/// Alice is in Book Club and has an organization and a reminder. Bob is in Work. Carol is archived.
private func people() -> [[String: Any]] {
    [
        Fixture.contact(3, "Alice", details: [
            "circles": ["Book Club"], "organization": "Acme",
            "reminders": [Fixture.reminder(12, owner: 3, message: "Call", remindAt: "2026-12-20T00:00:00Z")],
        ]),
        Fixture.contact(4, "Bob", details: ["circles": ["Work"]]),
        Fixture.contact(5, "Carol", archived: true, details: ["circles": ["Work"]]),
    ]
}

private func draft(_ change: (inout BulkEditDraft) -> Void) -> BulkEditDraft {
    var draft = BulkEditDraft()
    change(&draft)
    return draft
}

private func edit(of contacts: Set<ContactID> = [alice, bob], known: [String] = ["Book Club", "Work"],
                  _ change: (inout BulkEditDraft) -> Void) throws -> BulkEdit {
    try draft(change).edit(of: contacts, known: known, enabled: allFields)
}

/// True for the first matching request only.
private final class Once: Sendable {
    private let pending = Mutex(true)
    func take() -> Bool {
        pending.withLock { pending in
            defer { pending = false }
            return pending
        }
    }
}

private func isBulk(_ request: URLRequest) -> Bool { StubServer.path(request) == "/api/v1/contacts/bulk-update" }
private func isContactsPage(_ request: URLRequest) -> Bool { StubServer.path(request) == "/api/v1/contacts" }

private func bulkBodies(_ server: ContactServer) -> [JSONObject] {
    server.requests.filter(isBulk).map(ContactServer.body)
}

@MainActor private func signedIn(_ server: ContactServer) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func wait(until condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    let met = condition()
    try #require(met)
}

@Suite struct BulkEditBodyTests {
    private static let ids = JSONValue.array([.integer(3), .integer(4)])

    @Test(arguments: [
        (draft { $0[circle: "Work"] = .add }, ["add_circles": .array([.string("Work")])]),
        (draft { $0[circle: "Work"] = .remove }, ["remove_circles": .array([.string("Work")])]),
        (draft { $0.typedCircle = " Chess " }, ["add_circles": .array([.string("Chess")])]),
        (draft { $0.archived = true }, ["archived": .bool(true)]),
        (draft { $0.archived = false }, ["archived": .bool(false)]),
        (draft { $0.text[.city] = " Oslo\n" }, ["city": .string("Oslo"), "only_empty": .bool(true)]),
        (draft { $0.text[.organization] = "Umbrella"; $0.replacesValues = true }, ["organization": .string("Umbrella")]),
        (draft {
            for field in BulkTextField.allCases { $0.text[field] = field.label }
            $0.text[.role] = "  "
        }, [
            "city": .string("City"), "organization": .string("Organization"), "department": .string("Department"),
            "job_title": .string("Job Title"), "work_information": .string("Work Information"),
            "how_we_met": .string("How We Met"), "food_preference": .string("Food Preferences"), "only_empty": .bool(true),
        ]),
        // Replacing means nothing without a text.
        (draft { $0.archived = true; $0.replacesValues = true }, ["archived": .bool(true)]),
    ] as [(BulkEditDraft, JSONObject)])
    func theBodyHoldsOnlyTheChange(draft: BulkEditDraft, change: JSONObject) async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let edit = try draft.edit(of: [bob, alice], known: ["Work"], enabled: allFields)

        _ = try await server.client().bulkUpdate(edit)

        #expect(server.writes == ["POST /api/v1/contacts/bulk-update"])
        #expect(bulkBodies(server) == [change.merging(["contact_ids": Self.ids]) { $1 }])
    }

    @Test(arguments: [
        (Fixture.json(["updated": 2]), 200, SendFailure.outcomeUnknown(.unexpectedResponse(context: "contacts/bulk-update"))),
        (Data("<html>".utf8), 502, .outcomeUnknown(.notMeerkat(httpStatus: 502))),
        (Fixture.error("INVALID_INPUT", "Invalid input"), 400, .rejected(message: "Invalid input")),
        (Fixture.error("NOT_FOUND", "Contact not found"), 404, .gone),
        (Fixture.error("DATABASE_ERROR", "Failed"), 500, .notSaved(.server(code: "DATABASE_ERROR", message: "Failed"))),
    ])
    func aFailureSaysWhatIsKnown(body: Data, status: Int, failure: SendFailure) async throws {
        let server = StubServer { _ in .init(status: status, body: body) }
        let edit = try edit { $0.archived = false }
        await #expect(throws: failure) { try await server.client().bulkUpdate(edit) }
    }
}

@Suite struct BulkEditDraftTests {
    @Test func aFormWithNoChangeIsNoEdit() {
        for unchanged in [
            BulkEditDraft(),
            draft { $0.replacesValues = true },
            draft { $0.typedCircle = "  "; $0.text[.city] = "\n" },
            draft { $0[circle: "Work"] = .add; $0[circle: "Work"] = nil },
        ] {
            #expect(throws: BulkEditDraft.Problem.noChange) {
                try unchanged.edit(of: [alice], known: ["Work"], enabled: allFields)
            }
        }
        #expect(BulkEditDraft.Problem.noChange.message == nil)
    }

    @Test func meerkatTakesOneToAThousandContacts() throws {
        let thousand = Set((1...1000).map { ContactID(rawValue: $0) })
        #expect(try edit(of: thousand) { $0.archived = true }.contacts == thousand.sorted())
        #expect(throws: BulkEditDraft.Problem.tooManyContacts) {
            try edit(of: thousand.union([ContactID(rawValue: 1001)])) { $0.archived = true }
        }
        #expect(throws: BulkEditDraft.Problem.noContacts) { try edit(of: []) { $0.archived = true } }
    }

    /// Meerkat's limits (`models/dtos.go`, 2.0.1), in code points: this emoji is one character of seven.
    @Test(arguments: [
        (BulkTextField.city, 200), (.organization, 200), (.department, 200), (.jobTitle, 200), (.role, 200),
        (.workInformation, 1000), (.howWeMet, 1000), (.foodPreference, 500),
    ])
    func aTextHoldsAsManyCodePointsAsMeerkatTakes(field: BulkTextField, limit: Int) throws {
        let family = "👨‍👩‍👧‍👦"
        let longest = family + String(repeating: "x", count: limit - family.unicodeScalars.count)
        #expect(try edit { $0.text[field] = " \(longest) " }.text == [field: longest])
        #expect(throws: BulkEditDraft.Problem.textTooLong(field)) { try edit { $0.text[field] = longest + "x" } }
    }

    @Test func aCircleNameHoldsAHundredCodePointsAndAnEditFiftyCircles() throws {
        let longest = String(repeating: "c", count: 100)
        #expect(try edit { $0.typedCircle = longest }.addedCircles == [longest])
        for change in [BulkEditDraft.CircleChange.add, .remove] {
            #expect(throws: BulkEditDraft.Problem.circleTooLong(longest + "c")) { try edit { $0[circle: longest + "c"] = change } }
            #expect(throws: BulkEditDraft.Problem.tooManyCircles) {
                try edit { draft in for n in 1...51 { draft[circle: "Circle \(n)"] = change } }
            }
        }
        let most = try edit { draft in
            for n in 1...50 { draft[circle: "New \(n)"] = .add }
            for n in 1...50 { draft[circle: "Old \(n)"] = .remove }
        }
        #expect(most.addedCircles.count == 50)
        #expect(most.removedCircles.count == 50)
    }

    @Test func aNewCircleThatDiffersFromAKnownOneInCaseIsThatOne() throws {
        #expect(try edit { $0.typedCircle = "book CLUB " }.addedCircles == ["Book Club"])

        var typed = draft { $0.typedCircle = "WORK" }
        typed.addTypedCircle(among: ["Book Club", "Work"])
        #expect(typed[circle: "Work"] == .add)
        #expect(typed.typedCircle.isEmpty)
        #expect(typed.circleChoices(known: ["Book Club", "Work"], selected: []).map(\.name) == ["Book Club", "Work"])
    }

    @Test func aCircleIsNeverBothAddedAndRemoved() throws {
        let edit = try edit {
            $0[circle: "Work"] = .remove
            $0[circle: "work"] = .add
            $0[circle: "Book Club"] = .add
            $0[circle: "BOOK CLUB"] = .remove
        }
        #expect(edit.addedCircles == ["work"])
        #expect(edit.removedCircles == ["BOOK CLUB"])
    }

    @Test func onlyACircleThatASelectedContactHasCanBeRemoved() throws {
        let people = try people().map { try #require(Person(record: jsonObject($0))) }
        let draft = draft { $0[circle: "Chess"] = .add }

        let choices = draft.circleChoices(known: ["Book Club", "Family", "work"], selected: Array(people.dropFirst()))

        #expect(choices.map(\.name) == ["Book Club", "Chess", "Family", "work"])
        #expect(choices.filter(\.canRemove).map(\.name) == ["work"])
    }

    @Test func aCircleOfAnArchivedContactIsAChoiceWhenTheContactIsSelected() throws {
        let person = try #require(Person(record: jsonObject(Fixture.contact(9, "Dora", archived: true, details: ["circles": ["Old"]]))))
        #expect(BulkEditDraft().circleChoices(known: [], selected: [person]) == [.init(name: "Old", canRemove: true)])
    }

    @Test func aFieldShowsAndIsSentOnlyWhenTheAccountEnablesIt() throws {
        #expect(BulkTextField.shown(by: [.addresses, .role, .birthday]) == [.city, .role])
        #expect(BulkTextField.shown(by: [.emails]).isEmpty)

        let draft = draft { $0.text = [.city: "Oslo", .role: "Chair"] }
        #expect(try draft.edit(of: [alice], known: [], enabled: [.role]).text == [.role: "Chair"])
        #expect(throws: BulkEditDraft.Problem.noChange) { try draft.edit(of: [alice], known: [], enabled: [.emails]) }
    }

    @Test func onlyAnEditThatTakesSomethingAwayAsksFirst() throws {
        #expect(try edit { $0[circle: "Work"] = .remove; $0.text[.city] = "Oslo" }.confirmation == nil)
        #expect(try edit { $0.archived = false; $0.replacesValues = true }.confirmation == nil)

        let archive = try #require(try edit { $0.archived = true }.confirmation)
        #expect(archive.title == "Archive 2 Contacts?")
        #expect(archive.message.contains("reminders"))
        let replace = try #require(try edit(of: [alice]) {
            $0.text = [.role: "Chair", .city: "Oslo"]
            $0.replacesValues = true
        }.confirmation)
        #expect(replace.title == "Replace Values of 1 Contact?")
        #expect(replace.message.contains("City and Role"))
        let both = try #require(try edit { $0.archived = true; $0.text[.role] = "Chair"; $0.replacesValues = true }.confirmation)
        #expect(both.title == "Archive 2 Contacts and Replace Values?")
        #expect(both.message.contains("reminders") && both.message.contains("Role"))
    }

    @Test(arguments: [
        (BulkEditResult(updated: 1, kept: 0), "1 Contact Changed", ""),
        (BulkEditResult(updated: 1200, kept: 1), "1,200 Contacts Changed", "1 contact kept a value of its own."),
        (BulkEditResult(updated: 0, kept: 0), "Nothing Changed", "No contact needed this change."),
        (BulkEditResult(updated: 0, kept: 2), "Nothing Changed", "2 contacts kept a value of their own."),
        (BulkEditResult(updated: 0, kept: 0, followsLostReply: true), "Nothing Left to Change", "An earlier try may have made the change."),
        (BulkEditResult(updated: 2, kept: 0, followsLostReply: true), "2 Contacts Changed", ""),
    ])
    func theResultIsInWords(result: BulkEditResult, title: String, message: String) {
        #expect(result.title == title)
        #expect(result.message == message)
    }
}

@Suite @MainActor struct ContactSelectionTests {
    /// The ids that Select All takes, when the list shows these results.
    private func all(_ model: AppModel, _ query: String = "", circle: String? = nil, archived: Bool = false) throws -> Set<ContactID> {
        var selection: Set<ContactID> = []
        selection.selectAll(of: try #require(model.snapshot).search(query, circle: circle, includeArchived: archived))
        return selection
    }

    @Test func selectAllTakesWhatTheListShows() async throws {
        let model = await signedIn(ContactServer(contacts: people(), release: .v2))
        #expect(try all(model) == [alice, bob])
        #expect(try all(model, archived: true) == [alice, bob, carol])
        #expect(try all(model, circle: "Work") == [bob])
        #expect(try all(model, circle: "Work", archived: true) == [bob, carol])
        #expect(try all(model, "alice") == [alice])
        #expect(try all(model, "smith", circle: "Book Club") == [alice])
        #expect(try all(model, "carol") == [carol], "a search shows archived contacts too")
    }

    @Test func selectAllIsNotCutToASectionAndKeepsEarlierPicks() async throws {
        let many = (10..<30).map { Fixture.contact($0, "Dora", last: "Jones") }
        let model = await signedIn(ContactServer(contacts: people() + many, release: .v2))
        var selection: Set<ContactID> = [alice]
        selection.selectAll(of: try #require(model.snapshot).search("dora"))
        #expect(selection == Set((10..<30).map { ContactID(rawValue: $0) }).union([alice]))
    }

    @Test func aContactThatARefreshRemovesLeavesTheSelection() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let selection: Set<ContactID> = [alice, carol]
        #expect(selection.held(by: model.directory) == [alice, carol], "a contact that the list doesn't show stays")
        server.trash(3)
        await model.refresh()
        #expect(selection.held(by: model.directory) == [carol])
    }
}

@Suite @MainActor struct BulkEditorTests {
    @Test func onlyASignedInMeerkat2AccountCanBulkEdit() async throws {
        let signedOut = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                                 stubProtocols: [StubProtocol.self])
        #expect(!signedOut.canBulkEdit)
        #expect(signedOut.bulkEditor() == nil)
        let older = await signedIn(ContactServer(contacts: people(), release: .v1))
        #expect(older.canEdit)
        #expect(!older.canBulkEdit)
        #expect(older.bulkEditor() == nil)
        let newer = await signedIn(ContactServer(contacts: people(), release: .v2))
        #expect(newer.canBulkEdit)
        #expect(newer.bulkEditor() != nil)
    }

    @Test func aSuccessSaysWhatChangedAndARefreshShowsIt() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())

        await editor.apply(try edit {
            $0[circle: "Work"] = .add
            $0.text[.organization] = "Umbrella"
        })

        #expect(editor.phase == .finished(BulkEditResult(updated: 2, kept: 1)))
        try await wait { model.directory.person(alice)?.circles == ["Book Club", "Work"] }
        #expect(model.directory.person(alice)?.details.organization == "Acme")
        #expect(model.directory.person(bob)?.details.organization == "Umbrella")
    }

    @Test func archivingLandsWithTheRemindersGone() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())

        await editor.apply(try edit { $0.archived = true })

        try await wait { model.directory.person(alice)?.isArchived == true }
        #expect(model.directory.person(alice)?.details.reminders == .empty)
        #expect(model.directory.person(bob)?.isArchived == true)
    }

    @Test func aChangeThatEveryContactHasSaysSo() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let editor = try #require(await signedIn(server).bulkEditor())
        await editor.apply(try edit(of: [bob]) { $0[circle: "work"] = .add })
        #expect(editor.phase == .finished(BulkEditResult(updated: 0, kept: 0)))
    }

    @Test func aRefreshInFlightDoesNotHideTheChange() async throws {
        let holds = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        let server = ContactServer(contacts: people(), release: .v2) { request, meerkat in
            let reply = try meerkat(request)
            // The page read before the change waits until after it.
            if isContactsPage(request), holds.withLock({ held in defer { held = false }; return held }) { release.wait() }
            return reply
        }
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())
        holds.withLock { $0 = true }
        let refresh = Task { await model.refresh() }
        try await wait { server.requests.filter(isContactsPage).count == 2 }

        await editor.apply(try edit { $0[circle: "Chess"] = .add })
        #expect(editor.phase == .finished(BulkEditResult(updated: 2, kept: 0)), "the result does not wait for the refresh")
        release.signal()
        await refresh.value

        try await wait { model.directory.person(bob)?.circles == ["Work", "Chess"] }
        #expect(server.requests.filter(isContactsPage).count == 3)
    }

    @Test func aRefusalKeepsTheFormAndReadsNothingAgain() async throws {
        let server = ContactServer(contacts: people(), release: .v2) { request, meerkat in
            guard isBulk(request) else { return try meerkat(request) }
            return .init(status: 400, body: Fixture.error("INVALID_INPUT", "Invalid input"))
        }
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())
        let edit = try edit { $0.archived = true }

        await editor.apply(edit)

        #expect(editor.phase == .failed(.rejected(message: "Invalid input"), edit))
        #expect(!model.isRefreshing)
        editor.dismiss()
        #expect(editor.phase == .idle)
        #expect(server.requests.filter(isContactsPage).count == 1)
    }

    /// Meerkat writes no contact that already is as asked, so the same edit goes again.
    @Test func tryAgainAfterALostReplySendsTheSameEditAndSaysThatItMayHaveLanded() async throws {
        let first = Once()
        let server = ContactServer(contacts: people(), release: .v2) { request, meerkat in
            let reply = try meerkat(request)
            if isBulk(request), first.take() { throw URLError(.networkConnectionLost) }
            return reply
        }
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())
        let edit = try edit { $0[circle: "Work"] = .remove; $0.text[.city] = "Oslo"; $0.replacesValues = true }

        await editor.apply(edit)
        #expect(editor.phase == .failed(.outcomeUnknown(connectionLost), edit))
        try await wait { model.directory.person(bob)?.circles.isEmpty == true }

        // As the alert's Try Again: the alert closes, then the same edit goes again.
        editor.dismiss()
        await editor.apply(edit)

        #expect(editor.phase == .finished(BulkEditResult(updated: 0, kept: 0, followsLostReply: true)))
        #expect(bulkBodies(server).count == 2)
        #expect(Set(bulkBodies(server)).count == 1)
    }

    @Test func anotherEditAfterALostReplyIsNotTakenForTheSameOne() async throws {
        let first = Once()
        let server = ContactServer(contacts: people(), release: .v2) { request, meerkat in
            if isBulk(request), first.take() { throw URLError(.networkConnectionLost) }
            return try meerkat(request)
        }
        let editor = try #require(await signedIn(server).bulkEditor())
        await editor.apply(try edit { $0.archived = true })
        editor.dismiss()
        await editor.apply(try edit { $0.archived = false })
        #expect(editor.phase == .finished(BulkEditResult(updated: 0, kept: 0)))
    }

    @Test func aContactThatIsGoneChangesNoneAndHasLeftWhenTheFormComesBack() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())
        let selection: Set<ContactID> = [alice, bob]
        let draft = draft { $0[circle: "Chess"] = .add }
        let sent = try draft.edit(of: selection, known: [], enabled: allFields)
        server.remove(3)

        await editor.apply(sent)

        #expect(editor.phase == .failed(.gone, sent))
        #expect(server.contact(4)?["circles"] == .array([.string("Work")]))
        let left = selection.held(by: model.directory)
        #expect(left == [bob])
        editor.dismiss()
        await editor.apply(try draft.edit(of: left, known: [], enabled: allFields))
        #expect(editor.phase == .finished(BulkEditResult(updated: 1, kept: 0)))
    }

    @Test func aContactInTheTrashIsSkipped() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())
        server.trash(3)
        await editor.apply(try edit { $0[circle: "Chess"] = .add })
        #expect(editor.phase == .finished(BulkEditResult(updated: 1, kept: 0)))
        try await wait { model.directory.person(alice) == nil }
    }

    @Test func anEditThatFinishesAfterSignOutTouchesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ContactServer(contacts: people(), release: .v2) { request, meerkat in
            if isBulk(request) { release.wait() }
            return try meerkat(request)
        }
        let other = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let editor = try #require(model.bulkEditor())
        let edit = try edit { $0[circle: "Chess"] = .add }
        let write = Task { await editor.apply(edit) }
        try await wait { server.requests.contains(where: isBulk) }

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        let (before, otherBefore) = (server.requests.count, other.requests.count)
        release.signal()
        await write.value
        try await Task.sleep(for: .milliseconds(200))

        #expect(server.contact(4)?["circles"] == .array([.string("Work"), .string("Chess")]))
        #expect(model.directory.person(bob)?.circles == ["Work"])
        #expect(server.requests.count == before, "no refresh of the account that signed out")
        #expect(other.requests.count == otherBefore, "and none of the other one")
    }

    @Test func oneEditRunsAtATime() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ContactServer(contacts: people(), release: .v2) { request, meerkat in
            if isBulk(request) { release.wait() }
            return try meerkat(request)
        }
        let editor = try #require(await signedIn(server).bulkEditor())
        let first = try edit { $0.archived = true }
        let second = try edit { $0.archived = false }
        let write = Task { await editor.apply(first) }
        try await wait { server.requests.contains(where: isBulk) }
        await editor.apply(second)
        #expect(editor.isBusy)
        release.signal()
        await write.value
        #expect(bulkBodies(server).count == 1)
    }
}
