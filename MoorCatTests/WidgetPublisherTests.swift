import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import MoorCat

/// What the widgets can read after each thing that changes the app's snapshot.
@Suite @MainActor struct WidgetPublisherTests {
    private let widgets = WidgetReader()

    private static func reminder(_ id: Int, _ message: String) -> [String: Any] {
        Fixture.reminder(id, owner: 3, message: message, remindAt: "2026-12-06T00:00:00Z")
    }

    private func model(_ credentials: Credentials, folder: URL = Sample.temporaryFolder(),
                       widgets: WidgetReader? = nil) -> AppModel {
        AppModel(store: InMemoryCredentialStore(credentials), snapshotFolder: folder,
                 widgets: (widgets ?? self.widgets).publisher, stubProtocols: [StubProtocol.self])
    }

    @Test func aRefreshGivesTheWidgetsItsDigestOnce() async throws {
        let server = ReminderServer(reminders: [Self.reminder(7, "Call")], contacts: [3])
        let model = model(server.credentials)
        #expect(try widgets.read() == nil)

        await model.refresh()
        #expect(try widgets.read()?.reminders.map(\.message) == ["Call"])
        #expect(widgets.reloads == 1)

        await model.refresh()
        #expect(widgets.reloads == 1, "nothing the widgets draw changed")

        server.edit(7) { $0["message"] = .string("Write") }
        await model.refresh()
        #expect(try widgets.read()?.reminders.map(\.message) == ["Write"])
        #expect(widgets.reloads == 2)
    }

    @Test func thumbnailsThatLandCostNoReload() async throws {
        let contact = Fixture.contact(3, "Ada", birthday: "--12-06", thumbnail: Fixture.thumbnailPath(3, version: "a"))
        let page = Fixture.page([contact], total: 1)
        let server = StubServer(contacts: { request in
            StubServer.path(request).hasSuffix("/profile_picture")
                ? .jpeg(Fixture.jpeg(3)) : .init(status: 200, body: page)
        })
        let model = model(server.credentials)

        await model.refresh()
        await model.thumbnailFill?.value

        #expect(model.directory.person(ContactID(rawValue: 3))?.thumbnail.jpeg == Fixture.jpeg(3))
        #expect(try widgets.read()?.birthdays.map(\.name) == ["Ada Smith"])
        #expect(widgets.reloads == 1)
    }

    @Test func aCompletedReminderLeavesTheWidgetsWithoutARefresh() async throws {
        let server = ReminderServer(reminders: [Self.reminder(7, "Call"), Self.reminder(8, "Write")], contacts: [3])
        let model = model(server.credentials)
        await model.refresh()

        await model.completer(ReminderResource.self, 7)?.complete()

        #expect(try widgets.read()?.reminders.map(\.message) == ["Write"])
        #expect(widgets.reloads == 2)
    }

    @Test func aLaunchWhileOfflineGivesTheWidgetsTheSavedCopy() async throws {
        let offline = Mutex(false)
        let server = ReminderServer(reminders: [Self.reminder(7, "Call")], contacts: [3]) { request, meerkat in
            if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let folder = Sample.temporaryFolder()
        await model(server.credentials, folder: folder).refresh()

        offline.withLock { $0 = true }
        let empty = WidgetReader()
        let relaunched = model(server.credentials, folder: folder, widgets: empty)
        await relaunched.refresh()

        #expect(relaunched.refreshError == .unreachable(.notConnectedToInternet))
        #expect(try empty.read()?.reminders.map(\.message) == ["Call"])
    }

    @Test func signOutLeavesNoKeyAndNoFileAndReloads() async throws {
        let model = model(ReminderServer(reminders: [Self.reminder(7, "Call")], contacts: [3]).credentials)
        await model.refresh()
        #expect(widgets.holdsKeyOrFile)

        model.signOut()

        #expect(!widgets.holdsKeyOrFile)
        #expect(widgets.reloads == 2)
    }

    @Test func aRejectedTokenLeavesNoKeyAndNoFile() async throws {
        let rejects = Mutex(false)
        let server = ReminderServer(reminders: [Self.reminder(7, "Call")], contacts: [3]) { request, meerkat in
            if rejects.withLock({ $0 }) { return .init(status: 401, body: Fixture.error("TOKEN_INVALID")) }
            return try meerkat(request)
        }
        let model = model(server.credentials)
        await model.refresh()
        #expect(widgets.holdsKeyOrFile)

        rejects.withLock { $0 = true }
        await model.refresh()

        #expect(!widgets.holdsKeyOrFile)
    }

    @Test func aRefreshThatFinishesAfterSignOutWritesNothing() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ReminderServer(reminders: [Self.reminder(7, "Call")], contacts: [3]) { request, meerkat in
            if StubServer.path(request) == "/api/v1/notes" { release.wait() }
            return try meerkat(request)
        }
        let model = model(server.credentials)
        let refresh = Task { await model.refresh() }
        try await arrival(server) { StubServer.path($0) == "/api/v1/notes" }

        model.signOut()
        release.signal()
        await refresh.value

        #expect(!widgets.holdsKeyOrFile)
    }

    @Test func aCompletionThatFinishesAfterSignOutLeavesTheNextAccountsWidgetsAlone() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ReminderServer(reminders: [Self.reminder(7, "Call"), Self.reminder(8, "Write")],
                                    contacts: [3]) { request, meerkat in
            if request.httpMethod == "POST" { release.wait() }
            return try meerkat(request)
        }
        let other = ReminderServer(reminders: [Self.reminder(7, "Visit")], contacts: [3])
        let model = model(server.credentials)
        await model.refresh()
        let completer = try #require(model.completer(ReminderResource.self, 7))
        let completion = Task { await completer.complete() }
        try await arrival(server) { $0.httpMethod == "POST" }

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        #expect(!widgets.holdsKeyOrFile)
        await model.refresh()
        release.signal()
        await completion.value

        #expect(completer.phase == .finished)
        #expect(try widgets.read()?.reminders.map(\.message) == ["Visit"])
    }

    @Test func aKeychainThatRefusesTheKeyChangesNothingInTheApp() async throws {
        let refusing = WidgetReader(refuses: true)
        let server = ReminderServer(reminders: [Self.reminder(7, "Call")], contacts: [3])
        let model = model(server.credentials, widgets: refusing)

        await model.refresh()

        #expect(model.refreshError == nil)
        #expect(model.snapshot?.dueReminderCount(today: CalendarDay(2026, 12, 6)) == 1)
        #expect(!FileManager.default.fileExists(atPath: refusing.store.url.path()))
        model.signOut()
        #expect(model.phase == .signedOut(server: server.credentials.server, notice: nil))
    }

    private func arrival(_ server: ReminderServer, _ matches: (URLRequest) -> Bool) async throws {
        for _ in 0..<500 where !server.requests.contains(where: matches) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let arrived = server.requests.contains(where: matches)
        try #require(arrived)
    }
}

/// Stands in for the widget extension: it reads the store the app writes, and counts reloads.
@MainActor private final class WidgetReader {
    let store: WidgetDigestStore
    private(set) var reloads = 0
    private(set) lazy var publisher = WidgetPublisher(store: store) { [weak self] in self?.reloads += 1 }

    init(refuses: Bool = false) {
        store = WidgetDigestStore(folder: Sample.temporaryFolder(), keys: InMemoryWidgetKeyStore(refuses: refuses))
    }

    func read() throws -> WidgetDigest? { try store.read() }

    var holdsKeyOrFile: Bool {
        (try? store.keys.load()) != nil || FileManager.default.fileExists(atPath: store.url.path())
    }
}
