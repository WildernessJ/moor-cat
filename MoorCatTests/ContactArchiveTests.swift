import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)

/// Alice with one reminder, and Bob.
private func people(aliceArchived: Bool = false) -> [[String: Any]] {
    [
        Fixture.contact(3, "Alice", archived: aliceArchived, details: [
            "circles": ["Book Club"],
            "reminders": aliceArchived
                ? [] : [Fixture.reminder(12, owner: 3, message: "Call", remindAt: "2026-12-20T00:00:00Z")],
        ]),
        Fixture.contact(4, "Bob"),
    ]
}

@Suite struct ContactArchiveClientTests {
    @Test func archiveIsOneBodilessPostAndTheServerDropsTheReminders() async throws {
        let server = ContactServer(contacts: people())

        try await server.client().setArchived(true, of: alice)

        #expect(server.writes == ["POST /api/v1/contacts/3/archive"])
        #expect(server.requests.allSatisfy { $0.httpBody == nil })
        #expect(server.contact(3)?["archived"] == .bool(true))
        let held = try await server.client().fetch(ContactResource.self, alice).value
        #expect(held.details.reminders == .empty)
    }

    @Test func unarchiveClearsTheFlag() async throws {
        let server = ContactServer(contacts: people(aliceArchived: true))

        try await server.client().setArchived(false, of: alice)

        #expect(server.writes == ["POST /api/v1/contacts/3/unarchive"])
        #expect(server.contact(3)?["archived"] == .bool(false))
    }

    @Test(arguments: [
        Fixture.json(Fixture.contact(3, "Alice", archived: false)),
        Fixture.json(["message": "ok"]),
        Data("<html>".utf8),
    ])
    func aReplyThatIsNotArchivedMayHaveLanded(body: Data) async throws {
        let server = StubServer { _ in StubServer.Reply(status: 200, body: body) }
        await #expect(throws: SendFailure.outcomeUnknown(.unexpectedResponse(context: "contacts/3/archive.archived"))) {
            try await server.client().setArchived(true, of: alice)
        }
    }

    @Test func aDeletedContactIsGone() async throws {
        let server = ContactServer(contacts: [Fixture.contact(4, "Bob")])
        await #expect(throws: SendFailure.gone) {
            try await server.client().setArchived(true, of: alice)
        }
    }

    @Test func aServerErrorWasNotSavedAndCanBeSentAgain() async throws {
        let server = StubServer { _ in
            StubServer.Reply(status: 500, body: Fixture.error("DATABASE_ERROR", "Failed to archive contact"))
        }
        do throws(SendFailure) {
            try await server.client().setArchived(true, of: alice)
            Issue.record("expected a failure")
        } catch {
            #expect(error == .notSaved(.server(code: "DATABASE_ERROR", message: "Failed to archive contact")))
            #expect(error.canResend)
        }
    }

    @Test func aRequestThatNeverLeftWasNotSaved() async throws {
        let server = StubServer { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: SendFailure.notSaved(.unreachable(.notConnectedToInternet))) {
            try await server.client().setArchived(false, of: alice)
        }
    }

    @Test func theConfirmationSaysTheRemindersGoForGood() {
        let confirmation = ContactResource.archiveConfirmation(name: "Ada Lovelace")
        #expect(confirmation.title == "Archive Ada Lovelace?")
        #expect(confirmation.message == "Meerkat deletes all reminders of Ada Lovelace. "
            + "You can unarchive Ada Lovelace later, but the reminders won't be restored.")
    }
}

@Suite struct ArchivedDirectoryTests {
    private func directory() throws -> Directory {
        let people = try people().map { try #require(Person(record: jsonObject($0))) }
        return Directory(people: people, rows: [])
    }

    @Test func archivingSetsTheFlagAndDropsTheReminders() throws {
        let directory = try directory()
        #expect(directory.person(alice)?.details.reminders.reminders.count == 1)

        let archived = try #require(directory.settingArchived(alice, true))

        let person = try #require(archived.person(alice))
        #expect(person.isArchived)
        #expect(person.details.reminders == .empty)
        #expect(archived.circles.isEmpty, "an archived contact's circle leaves the filter")
        #expect(archived.person(ContactID(rawValue: 4)) == directory.person(ContactID(rawValue: 4)))
    }

    @Test func archivingTwiceIsArchivingOnce() throws {
        let once = try #require(try directory().settingArchived(alice, true))
        let twice = try #require(once.settingArchived(alice, true))
        #expect(twice.people == once.people)
    }

    @Test func unarchivingClearsTheFlagAndBringsNoReminderBack() throws {
        let archived = try #require(try directory().settingArchived(alice, true))

        let back = try #require(archived.settingArchived(alice, false))

        #expect(back.person(alice)?.isArchived == false)
        #expect(back.person(alice)?.details.reminders == .empty)
        #expect(back.circles == ["Book Club"])
    }

    @Test func anUnknownContactPlacesNothing() throws {
        #expect(try directory().settingArchived(ContactID(rawValue: 99), true) == nil)
    }

    @Test func theListShowsArchivedContactsInPlaceOnlyWhenAsked() throws {
        let directory = try #require(try directory().settingArchived(alice, true))

        #expect(directory.search("").map(\.firstName) == ["Bob"])
        #expect(directory.search("", includeArchived: true).map(\.firstName) == ["Alice", "Bob"])
        #expect(directory.search("", circle: "Book Club").isEmpty)
        #expect(directory.search("", circle: "Book Club", includeArchived: true).map(\.firstName) == ["Alice"])
    }

    @Test func aSearchListsArchivedContactsLastEitherWay() throws {
        let directory = try #require(try directory().settingArchived(alice, true))

        for includeArchived in [false, true] {
            #expect(directory.search("smith", includeArchived: includeArchived).map(\.firstName) == ["Bob", "Alice"])
        }
    }
}

@MainActor private func signedIn(_ server: ContactServer) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@Suite @MainActor struct ContactArchiverTests {
    @Test func archivingLandsOnThePageAndTheRemindersTab() async throws {
        let server = ContactServer(contacts: people())
        let model = await signedIn(server)
        let today = CalendarDay(2026, 12, 1)
        #expect(model.snapshot?.reminderAgenda(today: today).isEmpty == false)
        let archiver = try #require(model.contactArchiver(for: alice))

        await archiver.set(true)

        #expect(archiver.phase == .idle)
        let person = try #require(model.directory.person(alice))
        #expect(person.isArchived)
        #expect(model.snapshot?.reminderAgenda(today: today).isEmpty == true)
        #expect(model.directory.search("").map(\.firstName) == ["Bob"])

        await archiver.set(false)

        #expect(model.directory.person(alice)?.isArchived == false)
        #expect(server.writes == ["POST /api/v1/contacts/3/archive", "POST /api/v1/contacts/3/unarchive"])
    }

    @Test func aContactDeletedOnTheServerLeavesTheSnapshot() async throws {
        let server = ContactServer(contacts: people(), release: .v2, selfContact: 3)
        let model = await signedIn(server)
        let archiver = try #require(model.contactArchiver(for: alice))
        server.remove(3)

        await archiver.set(true)

        #expect(archiver.phase == .failed(.gone, archived: true))
        #expect(model.directory.person(alice) == nil)
        #expect(model.fieldSettings.selfContact == nil)
        #expect(model.directory.person(ContactID(rawValue: 4)) != nil)
    }

    @Test func tryAgainAfterALostReplySendsTheSameValueAgain() async throws {
        let firstPost = Mutex(true)
        let server = ContactServer(contacts: people()) { request, meerkat in
            let reply = try meerkat(request)
            let first = request.httpMethod == "POST" && firstPost.withLock { first in
                defer { first = false }
                return first
            }
            if first { throw URLError(.networkConnectionLost) }
            return reply
        }
        let model = await signedIn(server)
        let archiver = try #require(model.contactArchiver(for: alice))

        await archiver.set(true)

        #expect(archiver.phase == .failed(.outcomeUnknown(.unreachable(.networkConnectionLost)), archived: true))
        #expect(model.directory.person(alice)?.isArchived == false, "the page waits for an answer")

        // As the alert's Try Again: the alert closes, then the same value goes again.
        archiver.dismiss()
        await archiver.set(true)

        #expect(archiver.phase == .idle)
        #expect(server.writes == ["POST /api/v1/contacts/3/archive", "POST /api/v1/contacts/3/archive"])
        #expect(model.directory.person(alice)?.isArchived == true)
    }

    @Test func aWriteThatFinishesAfterSignOutChangesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ContactServer(contacts: people()) { request, meerkat in
            if request.httpMethod == "POST" { release.wait() }
            return try meerkat(request)
        }
        let other = ContactServer(contacts: people())
        let model = await signedIn(server)
        let archiver = try #require(model.contactArchiver(for: alice))
        let write = Task { await archiver.set(true) }
        for _ in 0..<500 where !server.requests.contains(where: { $0.httpMethod == "POST" }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(archiver.isBusy)

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await write.value

        #expect(server.contact(3)?["archived"] == .bool(true))
        #expect(model.directory.person(alice)?.isArchived == false, "the other account's Alice stays unarchived")
    }

    @Test func onlyAContactTheSignedInSnapshotHoldsCanChange() async throws {
        let signedOut = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                                 stubProtocols: [StubProtocol.self])
        #expect(signedOut.contactArchiver(for: alice) == nil)
        let model = await signedIn(ContactServer(contacts: people()))
        #expect(model.contactArchiver(for: alice) != nil)
        #expect(model.contactArchiver(for: ContactID(rawValue: 99)) == nil)
    }
}
