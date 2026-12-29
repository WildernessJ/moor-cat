import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)
private let bob = ContactID(rawValue: 4)
private let offline = MeerkatError.unreachable(.notConnectedToInternet)
private let connectionLost = MeerkatError.unreachable(.networkConnectionLost)

private func people() -> [[String: Any]] {
    [Fixture.contact(3, "Alice"), Fixture.contact(4, "Bob"), Fixture.contact(5, "Carol")]
}

/// Alice and Bob in the trash, Bob last, so he is listed first. Carol is not deleted.
private func serverWithTrash(retentionDays: Int = 30, middleware: ContactServer.Middleware? = nil) -> ContactServer {
    let server = ContactServer(contacts: people(), release: .v2, retentionDays: retentionDays, middleware: middleware)
    server.trash(3)
    server.trash(4)
    return server
}

private func isTrashLoad(_ request: URLRequest) -> Bool {
    request.httpMethod == "GET" && StubServer.path(request) == "/api/v1/trash/contacts"
}

private func isRestore(_ request: URLRequest) -> Bool { StubServer.path(request).hasSuffix("/restore") }

private func isContactsPage(_ request: URLRequest) -> Bool { StubServer.path(request) == "/api/v1/contacts" }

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

@MainActor private func signedIn(_ server: ContactServer) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func openTrash(_ server: ContactServer) async throws -> (model: AppModel, trash: ContactTrash) {
    let model = await signedIn(server)
    let trash = try #require(model.contactTrash())
    await trash.load()
    return (model, trash)
}

@MainActor private func wait(until condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    let met = condition()
    try #require(met)
}

@Suite struct TrashClientTests {
    private func reply(_ body: [String: Any]) -> StubServer {
        let data = Fixture.json(body)
        return StubServer { _ in StubServer.Reply(status: 200, body: data) }
    }

    @Test func theTrashKeepsMeerkatsOrderAndReadsBothKindsOfTime() async throws {
        let server = reply(["retention_days": 30, "contacts": [
            ["ID": 9, "firstname": "Sophia", "lastname": "Allen", "nickname": "Ace",
             "deleted_at": "2026-12-28T21:14:15.123456789Z", "purge_at": "2027-01-27T21:14:15.123456789Z"],
            ["ID": 3, "firstname": "Alice", "lastname": "", "nickname": "",
             "deleted_at": "2026-12-27T09:00:00-08:00", "purge_at": NSNull()],
        ]])

        let trash = try await server.client().trash()

        #expect(server.requests.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" } == ["GET /api/v1/trash/contacts"])
        #expect(trash.retentionDays == 30)
        #expect(trash.contacts.map(\.id) == [ContactID(rawValue: 9), alice])
        #expect(trash.contacts.map(\.displayName) == ["Sophia \"Ace\" Allen", "Alice"])
        let deleted = trash.contacts.map(\.deletedAt.timeIntervalSince1970)
        #expect(abs(deleted[0] - 1_798_492_455.123) < 0.01)
        #expect(deleted[1] == 1_798_390_800)
        let purge = try #require(trash.contacts[0].purgeAt)
        #expect(abs(purge.timeIntervalSince1970 - 1_801_084_455.123) < 0.01)
        #expect(trash.contacts[1].purgeAt == nil)
    }

    @Test func aReplyWithNoListIsAnErrorNotAnEmptyTrash() async throws {
        await #expect(throws: MeerkatError.unexpectedResponse(context: "contacts")) {
            try await reply(["message": "ok"]).client().trash()
        }
    }

    @Test(arguments: [
        (0, "Meerkat keeps deleted contacts here until you delete them for good."),
        (1, "Meerkat keeps deleted contacts here for 1 day, then deletes them for good."),
        (30, "Meerkat keeps deleted contacts here for 30 days, then deletes them for good."),
    ])
    func theNoteSaysHowLongMeerkatKeepsAContact(days: Int, note: String) {
        #expect(Trash(contacts: [], retentionDays: days).retentionNote == note)
    }

    @Test func aProxysErrorMayHaveLanded() async throws {
        let client = StubServer { _ in StubServer.Reply(status: 502, body: Data("<html>".utf8)) }.client()
        let unknown = SendFailure.outcomeUnknown(.notMeerkat(httpStatus: 502))
        await #expect(throws: unknown) { try await client.restoreContact(alice) }
        await #expect(throws: unknown) { try await client.purgeContact(alice) }
        await #expect(throws: unknown) { try await client.emptyTrash() }
    }

    @Test func aRestoreThatCannotTellGoneFromDoneIsUnknown() async throws {
        let server = serverWithTrash { request, meerkat in
            if StubServer.path(request) == "/api/v1/contacts/3" { throw URLError(.networkConnectionLost) }
            return try meerkat(request)
        }
        server.purge(3)
        await #expect(throws: SendFailure.outcomeUnknown(connectionLost)) {
            try await server.client().restoreContact(alice)
        }
    }

    @Test func aContactRestoredElsewhereCountsAsRestored() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        try await server.client().restoreContact(alice)
        #expect(server.contact(3) != nil)
    }
}

@Suite @MainActor struct ContactTrashTests {
    @Test func onlyASignedInMeerkat2AccountHasATrash() async throws {
        let signedOut = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                                 stubProtocols: [StubProtocol.self])
        #expect(!signedOut.hasTrash)
        #expect(signedOut.contactTrash() == nil)

        let older = await signedIn(ContactServer(contacts: people(), release: .v1))
        #expect(older.canEdit)
        #expect(!older.hasTrash)
        #expect(older.contactTrash() == nil)

        let newer = await signedIn(ContactServer(contacts: people(), release: .v2))
        #expect(newer.hasTrash)
        #expect(newer.contactTrash() != nil)
    }

    @Test func aContactDeletedInTheAppIsInTheTrash() async throws {
        let server = ContactServer(contacts: people(), release: .v2)
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(alice)))
        await editor.open()
        await editor.delete()
        #expect(model.directory.person(alice) == nil)

        let trash = try #require(model.contactTrash())
        #expect(trash.trash == nil)
        await trash.load()

        #expect(trash.trash?.contacts.map(\.displayName) == ["Alice Smith"])
        #expect(trash.trash?.retentionDays == 30)
    }

    @Test func aRestoreTakesTheRowAwayAndARefreshBringsTheContactBack() async throws {
        let server = serverWithTrash()
        let (model, trash) = try await openTrash(server)
        #expect(trash.trash?.contacts.map(\.id) == [bob, alice])
        #expect(model.directory.person(alice) == nil)

        await trash.perform(.restore(alice))

        #expect(trash.phase == .idle)
        #expect(trash.trash?.contacts.map(\.id) == [bob])
        #expect(server.trashedIDs == [4])
        try await wait { model.directory.person(alice) != nil }
        #expect(model.directory.person(bob) == nil)
    }

    @Test func aRestoreDuringARefreshStillBringsTheContactBack() async throws {
        let holds = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        let server = serverWithTrash { request, meerkat in
            let reply = try meerkat(request)
            // The first page read before the restore waits until after it.
            if isContactsPage(request), holds.withLock({ held in defer { held = false }; return held }) { release.wait() }
            return reply
        }
        let (model, trash) = try await openTrash(server)
        holds.withLock { $0 = true }
        let refresh = Task { await model.refresh() }
        try await wait { server.requests.filter(isContactsPage).count == 2 }

        await trash.perform(.restore(alice))
        #expect(trash.phase == .idle)
        #expect(trash.trash?.contacts.map(\.id) == [bob], "the row does not wait for the refresh")
        #expect(model.directory.person(alice) == nil)
        release.signal()
        await refresh.value

        try await wait { model.directory.person(alice) != nil }
        #expect(server.requests.filter(isContactsPage).count == 3)
        try await wait { !model.isRefreshing }
    }

    @Test func tryAgainAfterALostRestoreReplyEndsClean() async throws {
        let first = Once()
        let server = serverWithTrash { request, meerkat in
            let reply = try meerkat(request)
            if isRestore(request), first.take() { throw URLError(.networkConnectionLost) }
            return reply
        }
        let (model, trash) = try await openTrash(server)

        await trash.perform(.restore(alice))
        #expect(trash.phase == .failed(.outcomeUnknown(connectionLost), .restore(alice)))
        #expect(trash.trash?.contacts.map(\.id) == [bob, alice], "the row waits for an answer")

        // As the alert's Try Again: the alert closes, then the same action goes again.
        trash.dismiss()
        await trash.perform(.restore(alice))

        #expect(trash.phase == .idle)
        #expect(trash.trash?.contacts.map(\.id) == [bob])
        try await wait { model.directory.person(alice) != nil }
    }

    @Test func aRestoreOfAPurgedContactSaysSoAndDropsTheRow() async throws {
        let server = serverWithTrash()
        let (_, trash) = try await openTrash(server)
        server.purge(3)
        server.trash(5)

        await trash.perform(.restore(alice))

        #expect(trash.phase == .failed(.gone, .restore(alice)))
        #expect(trash.trash?.contacts.map(\.id) == [ContactID(rawValue: 5), bob], "the list is read again")
    }

    @Test func aPurgeRemovesTheRowHereAndOnTheServer() async throws {
        let server = serverWithTrash()
        let (_, trash) = try await openTrash(server)

        await trash.perform(.purge(alice))

        #expect(trash.phase == .idle)
        #expect(trash.trash?.contacts.map(\.id) == [bob])
        #expect(server.trashedIDs == [4])
        #expect(server.writes == ["DELETE /api/v1/trash/contacts/3"])
    }

    @Test func aContactPurgedElsewhereLeavesTheListWithNoError() async throws {
        let server = serverWithTrash()
        let (_, trash) = try await openTrash(server)
        server.purge(3)

        await trash.perform(.purge(alice))

        #expect(trash.phase == .idle)
        #expect(trash.trash?.contacts.map(\.id) == [bob])
    }

    @Test func anOfflinePurgeKeepsTheRowAndTryAgainPurgesIt() async throws {
        let first = Once()
        let server = serverWithTrash { request, meerkat in
            if request.httpMethod == "DELETE", first.take() { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let (_, trash) = try await openTrash(server)

        await trash.perform(.purge(alice))
        #expect(trash.phase == .failed(.notSaved(offline), .purge(alice)))
        #expect(trash.trash?.contacts.map(\.id) == [bob, alice])

        trash.dismiss()
        #expect(trash.phase == .idle)
        await trash.perform(.purge(alice))
        #expect(trash.phase == .idle)
        #expect(server.trashedIDs == [4])
    }

    @Test func emptyDeletesEveryContactInTheTrashAndNoOther() async throws {
        let server = serverWithTrash()
        let (_, trash) = try await openTrash(server)
        server.trash(5)

        await trash.perform(.empty)

        #expect(trash.phase == .idle)
        #expect(trash.trash?.contacts.isEmpty == true)
        #expect(server.trashedIDs.isEmpty)
        #expect(server.writes == ["DELETE /api/v1/trash/contacts"])
    }

    @Test func aFailedEmptyShowsWhatIsLeft() async throws {
        let failure = MeerkatError.server(code: "DATABASE_ERROR", message: "Failed to empty the trash")
        let server = serverWithTrash { request, meerkat in
            guard request.httpMethod == "DELETE" else { return try meerkat(request) }
            var bobOnly = request
            bobOnly.url?.append(path: "4")
            _ = try meerkat(bobOnly)
            return .init(status: 500, body: Fixture.error("DATABASE_ERROR", "Failed to empty the trash"))
        }
        let (_, trash) = try await openTrash(server)

        await trash.perform(.empty)

        #expect(trash.phase == .failed(.notSaved(failure), .empty))
        #expect(trash.trash?.contacts.map(\.id) == [alice])
    }

    @Test func oneActionRunsAtATime() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = serverWithTrash { request, meerkat in
            if request.httpMethod == "DELETE" { release.wait() }
            return try meerkat(request)
        }
        let (_, trash) = try await openTrash(server)
        let purge = Task { await trash.perform(.purge(alice)) }
        try await wait { trash.phase == .sending(.purge(alice)) }

        await trash.perform(.empty)
        #expect(trash.phase == .sending(.purge(alice)))
        release.signal()
        await purge.value

        #expect(server.writes == ["DELETE /api/v1/trash/contacts/3"])
        #expect(trash.trash?.contacts.map(\.id) == [bob])
    }

    @Test func aLoadThatStartedBeforeAnActionDoesNotBringTheRowBack() async throws {
        let holds = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        let server = serverWithTrash { request, meerkat in
            let reply = try meerkat(request)
            if isTrashLoad(request), holds.withLock({ held in defer { held = false }; return held }) { release.wait() }
            return reply
        }
        let (_, trash) = try await openTrash(server)
        holds.withLock { $0 = true }
        let reload = Task { await trash.load() }
        try await wait { server.requests.filter(isTrashLoad).count == 2 }

        await trash.perform(.purge(alice))
        server.trash(5)
        release.signal()
        await reload.value

        #expect(trash.trash?.contacts.map(\.id) == [ContactID(rawValue: 5), bob])
        #expect(trash.loadFailure == nil)
    }

    @Test func aRestoredContactThatIsDeletedAgainShowsAgain() async throws {
        let server = serverWithTrash()
        let (_, trash) = try await openTrash(server)
        await trash.perform(.restore(alice))
        server.trash(3)

        await trash.load()

        #expect(trash.trash?.contacts.map(\.id) == [alice, bob])
    }

    @Test func aFailedLoadSaysSoAndKeepsWhatAnEarlierOneBrought() async throws {
        let isOffline = Mutex(true)
        let server = serverWithTrash { request, meerkat in
            if isTrashLoad(request), isOffline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let (_, trash) = try await openTrash(server)
        #expect(trash.loadFailure == offline)
        #expect(trash.trash == nil)

        isOffline.withLock { $0 = false }
        await trash.load()
        #expect(trash.loadFailure == nil)
        #expect(trash.trash?.contacts.map(\.id) == [bob, alice])

        isOffline.withLock { $0 = true }
        await trash.load()
        #expect(trash.loadFailure == offline)
        #expect(trash.trash?.contacts.map(\.id) == [bob, alice])
    }

    @Test func aRestoreThatEndsAfterASignOutRefreshesNothing() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = serverWithTrash { request, meerkat in
            let reply = try meerkat(request)
            if isRestore(request) { release.wait() }
            return reply
        }
        let (model, trash) = try await openTrash(server)
        let restore = Task { await trash.perform(.restore(alice)) }
        try await wait { server.requests.contains(where: isRestore) }

        model.signOut()
        let requests = server.requests.count
        release.signal()
        await restore.value
        try await Task.sleep(for: .milliseconds(100))

        #expect(model.snapshot == nil)
        #expect(server.requests.count == requests)
    }
}
