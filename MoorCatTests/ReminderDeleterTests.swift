import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let ann = ContactID(rawValue: 3)

private func reminder(_ id: Int, _ message: String, owner: Int = 3) -> [String: Any] {
    Fixture.reminder(id, owner: owner, message: message, remindAt: "2027-07-0\(id)T00:00:00Z")
}

private var three: [[String: Any]] { [reminder(5, "Call"), reminder(6, "Visit"), reminder(7, "Write")] }

@MainActor private func signedIn(_ stub: StubServer) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(stub.credentials), snapshotFolder: Sample.temporaryFolder(),
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func reminderIDs(of id: ContactID = ann, in model: AppModel) -> [UInt] {
    model.directory.person(id)?.details.reminders.reminders.map(\.id) ?? []
}

private func deletes(_ server: ReminderServer) -> [String] {
    server.requests.filter { $0.httpMethod == "DELETE" }.map { StubServer.path($0) }
}

@Suite @MainActor struct ReminderDeletionOfferTests {
    /// Ann's editor after a save, opened from a contact that is deceased or not.
    private func offer(deceased: Bool = false, reminders: [[String: Any]] = three,
                       _ change: (inout ContactDraft) -> Void) async throws -> ReminderDeletionOffer? {
        let server = ContactServer(contacts: [
            Fixture.contact(3, "Ann", details: ["is_deceased": deceased, "reminders": reminders]),
            Fixture.contact(4, "Bob", details: ["reminders": [reminder(8, "Lunch", owner: 4)]]),
        ])
        let model = await signedIn(server.stub)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(ann)))
        await editor.open()
        change(&editor.draft)
        await editor.save()
        try #require(editor.phase == .finished)
        return editor.reminderDeletionOffer(in: model.directory)
    }

    @Test func markingAContactAsDeceasedOffersItsReminders() async throws {
        let offer = try #require(try await offer { $0.isDeceased = true })
        #expect(offer.ids == [5, 6, 7], "not Bob's")
        #expect(offer.title == "Delete this contact's 3 reminders?")
        let one = try await self.offer(reminders: [reminder(5, "Call")]) { $0.isDeceased = true }
        #expect(one?.title == "Delete this contact's reminder?")
    }

    @Test func noOtherSaveOffersThem() async throws {
        #expect(try await offer { $0.firstName = "Anna" } == nil)
        #expect(try await offer(deceased: true) { $0.deceasedDate = PartialDate(meerkat: "2020-06-14") } == nil)
        #expect(try await offer(deceased: true) { $0.isDeceased = false } == nil)
    }

    @Test func aContactWithNoReminderOffersNothing() async throws {
        #expect(try await offer(reminders: []) { $0.isDeceased = true } == nil)
    }

    @Test func aNewDeceasedContactOffersNothing() async throws {
        let model = await signedIn(ContactServer(contacts: []).stub)
        let editor = try #require(model.editor(EditTarget<ContactResource>.new(in: NoParent())))
        editor.draft.firstName = "Ann"
        editor.draft.isDeceased = true
        await editor.save()
        try #require(editor.phase == .finished)
        #expect(editor.reminderDeletionOffer(in: model.directory) == nil)
    }
}

@Suite @MainActor struct ReminderDeleterTests {
    @Test func everyOfferedReminderGoesFromTheServerAndThePage() async throws {
        let server = ReminderServer(reminders: three + [reminder(8, "Lunch", owner: 4)], contacts: [3, 4])
        let model = await signedIn(server.stub)
        #expect(reminderIDs(in: model) == [5, 6, 7])
        let deleter = try #require(model.reminderDeleter(for: ann))

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .idle)
        #expect([5, 6, 7].allSatisfy { server.reminder($0) == nil })
        #expect(reminderIDs(in: model).isEmpty)
        #expect(server.reminder(8) != nil && reminderIDs(of: ContactID(rawValue: 4), in: model) == [8])
    }

    @Test func aReminderAlreadyGoneCountsAsDeleted() async throws {
        let goneBeforeItsDelete = Mutex(false)
        let server = ReminderServer(reminders: three, contacts: [3]) { request, meerkat in
            let reply = try meerkat(request)
            // Another client deletes 6 after the app read the list: the app's own delete gets a 404.
            guard request.httpMethod == "DELETE", StubServer.path(request) == "/api/v1/reminders/6" else { return reply }
            goneBeforeItsDelete.withLock { $0 = true }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))
        server.remove(5)

        await deleter.delete([5, 6, 7])

        #expect(goneBeforeItsDelete.withLock { $0 })
        #expect(deleter.phase == .idle)
        #expect(server.reminder(7) == nil)
        #expect(reminderIDs(in: model).isEmpty)
    }

    @Test func aReminderChangedSinceTheOfferStillGoes() async throws {
        let server = ReminderServer(reminders: three, contacts: [3])
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))
        server.edit(6) { $0["message"] = .string("Visit on Sunday") }

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .idle)
        #expect(server.reminder(6) == nil)
        #expect(reminderIDs(in: model).isEmpty)
    }

    @Test func aReminderAddedSinceTheOfferOrMovedToAnotherContactStays() async throws {
        let server = ReminderServer(reminders: three, contacts: [3, 4])
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))
        let added = try await server.client().create(
            ReminderResource.self,
            ReminderDraft(message: "Funeral", day: CalendarDay(2027, 1, 9), recurrence: .once, byMail: false,
                          countsFromCompletion: false),
            in: ann, knownKeys: []).key
        server.edit(6) { $0["contact_id"] = .integer(4) }

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .idle)
        #expect(server.reminder(added) != nil && server.reminder(6) != nil)
        #expect(server.reminder(5) == nil && server.reminder(7) == nil)
        await model.refresh()
        #expect(reminderIDs(in: model) == [added])
    }

    @Test func aFailureInTheMiddleStopsAndTryAgainFinishes() async throws {
        let failing = Mutex(true)
        let server = ReminderServer(reminders: three, contacts: [3]) { request, meerkat in
            if request.httpMethod == "DELETE", StubServer.path(request) == "/api/v1/reminders/6",
               failing.withLock({ failing in defer { failing = false }; return failing }) {
                throw URLError(.notConnectedToInternet)
            }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .failed(.notSaved(.unreachable(.notConnectedToInternet)), left: [6, 7]))
        #expect(server.reminder(7) != nil, "it stops at the failure")
        #expect(reminderIDs(in: model) == [6, 7], "what was deleted is off the page")

        // As the alert's Try Again: the alert closes, then the ids that it showed go again.
        deleter.dismiss()
        await deleter.delete([6, 7])

        #expect(deleter.phase == .idle)
        #expect(server.reminder(6) == nil && server.reminder(7) == nil)
        #expect(reminderIDs(in: model).isEmpty)
    }

    @Test func tryAgainAfterALostReplyFinishes() async throws {
        let losing = Mutex(true)
        let server = ReminderServer(reminders: three, contacts: [3]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "DELETE", losing.withLock({ losing in defer { losing = false }; return losing }) {
                throw URLError(.networkConnectionLost)
            }
            return reply
        }
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase
            == .failed(.outcomeUnknown(.unreachable(.networkConnectionLost)), left: [5, 6, 7]))
        #expect(reminderIDs(in: model) == [5, 6, 7], "the page waits for an answer")

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .idle)
        #expect(deletes(server) == ["/api/v1/reminders/5", "/api/v1/reminders/6", "/api/v1/reminders/7"])
        #expect(reminderIDs(in: model).isEmpty)
    }

    @Test func aListThatCantBeReadDeletesNothing() async throws {
        let offline = Mutex(false)
        let server = ReminderServer(reminders: three, contacts: [3]) { request, meerkat in
            if offline.withLock({ $0 }), request.httpMethod == "GET" { throw URLError(.timedOut) }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))
        offline.withLock { $0 = true }

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .failed(.notSaved(.unreachable(.timedOut)), left: [5, 6, 7]))
        #expect(deletes(server).isEmpty)
        #expect(reminderIDs(in: model) == [5, 6, 7])
    }

    @Test func aContactDeletedOnTheServerLeavesTheSnapshot() async throws {
        let gone = Mutex(false)
        let server = ReminderServer(reminders: three, contacts: [3, 4]) { request, meerkat in
            if gone.withLock({ $0 }), StubServer.path(request) == "/api/v1/contacts/3/reminders" {
                return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
            }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))
        gone.withLock { $0 = true }

        await deleter.delete([5, 6, 7])

        #expect(deleter.phase == .failed(.gone, left: [5, 6, 7]))
        #expect(model.directory.person(ann) == nil)
        #expect(model.directory.person(ContactID(rawValue: 4)) != nil)
    }

    @Test func aDeleteThatFinishesAfterSignOutChangesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ReminderServer(reminders: [reminder(5, "Call")], contacts: [3]) { request, meerkat in
            if request.httpMethod == "DELETE" { release.wait() }
            return try meerkat(request)
        }
        let other = ReminderServer(reminders: [reminder(5, "Call")], contacts: [3])
        let model = await signedIn(server.stub)
        let deleter = try #require(model.reminderDeleter(for: ann))
        let delete = Task { await deleter.delete([5]) }
        for _ in 0..<500 where deletes(server).isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(deleter.isBusy)

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await delete.value

        #expect(server.reminder(5) == nil)
        #expect(reminderIDs(in: model) == [5], "the other account's reminder with the same id stays")
    }

    @Test func onlyAContactTheSignedInSnapshotHoldsGetsADeleter() async throws {
        let signedOut = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                                 stubProtocols: [StubProtocol.self])
        #expect(signedOut.reminderDeleter(for: ann) == nil)
        let model = await signedIn(ReminderServer(reminders: [], contacts: [3]).stub)
        #expect(model.reminderDeleter(for: ann) != nil)
        #expect(model.reminderDeleter(for: ContactID(rawValue: 99)) == nil)
    }
}
