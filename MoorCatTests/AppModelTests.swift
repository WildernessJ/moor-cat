import Foundation
import Synchronization
import Testing
@testable import MoorCat

@Suite @MainActor struct AppModelTests {
    @Test func launchesSignedInOnlyWithStoredCredentials() {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        #expect(AppModel(store: InMemoryCredentialStore()).phase == .signedOut(server: nil, notice: nil))
        let model = AppModel(store: InMemoryCredentialStore(server.credentials))
        #expect(model.phase == .signedIn(server: server.credentials.server))
        #expect(server.requests.isEmpty)
    }

    @Test func signInStoresCredentialsTheServerAccepted() async {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        let store = InMemoryCredentialStore()
        let model = AppModel(store: store, stubProtocols: [StubProtocol.self])

        let message = await model.signIn(serverInput: server.host, tokenInput: StubServer.token)

        #expect(message == nil)
        #expect(model.phase == .signedIn(server: server.credentials.server))
        #expect(store.stored == server.credentials)
    }

    @Test func failedVerifyStoresNothing() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("TOKEN_INVALID")) }
        let store = InMemoryCredentialStore()
        let model = AppModel(store: store, stubProtocols: [StubProtocol.self])

        let message = await model.signIn(serverInput: server.host, tokenInput: StubServer.token)

        #expect(message == AppModel.message(for: .tokenRejected))
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
    }

    @Test func invalidInputSendsNoRequest() async {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        let model = AppModel(store: InMemoryCredentialStore(), stubProtocols: [StubProtocol.self])
        #expect(await model.signIn(serverInput: "http://\(server.host)", tokenInput: StubServer.token) != nil)
        #expect(await model.signIn(serverInput: server.host, tokenInput: "not-a-token") != nil)
        #expect(server.requests.isEmpty)
    }

    @Test func refreshLoadsTheSnapshot() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { _ in .init(status: 200, body: body) }
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), stubProtocols: [StubProtocol.self])

        await model.refresh()

        #expect(model.directory.search("").map(\.firstName) == ["Alice"])
        #expect(model.lastRefresh != nil)
        #expect(model.refreshError == nil)
        #expect(!model.isRefreshing)
    }

    @Test func tokenRejectedDuringRefreshSignsOutAndDeletesStoredToken() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("TOKEN_INVALID")) }
        let store = InMemoryCredentialStore(server.credentials)
        let model = AppModel(store: store, stubProtocols: [StubProtocol.self])

        await model.refresh()

        #expect(model.phase == .signedOut(server: server.credentials.server,
                                          notice: AppModel.message(for: .tokenRejected)))
        #expect(store.stored == nil)
    }

    @Test func failedRefreshKeepsPreviousSnapshot() async {
        let calls = Counter()
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { _ in
            calls.next() == 1
                ? .init(status: 200, body: body)
                : .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "boom"))
        }
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), stubProtocols: [StubProtocol.self])

        await model.refresh()
        await model.refresh()

        #expect(model.directory.search("").map(\.firstName) == ["Alice"])
        #expect(model.refreshError == .server(code: "INTERNAL_ERROR", message: "boom"))
        #expect(model.phase == .signedIn(server: server.credentials.server))
    }

    @Test func failedFirstLoadIsDistinctFromAnEmptyDirectory() async {
        let calls = Counter()
        let server = StubServer { _ in
            calls.next() == 1
                ? .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED"))
                : .init(status: 200, body: Fixture.page([], total: 0))
        }
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), stubProtocols: [StubProtocol.self])

        await model.refresh()
        #expect(model.lastRefresh == nil)
        #expect(model.refreshError == .rateLimited)

        await model.refresh()
        #expect(model.lastRefresh != nil)
        #expect(model.refreshError == nil)
        #expect(model.directory.search("").isEmpty)
    }

    @Test func concurrentRefreshesShareOneRequestSet() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { _ in
            Thread.sleep(forTimeInterval: 0.2)
            return .init(status: 200, body: body)
        }
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), stubProtocols: [StubProtocol.self])

        async let first: Void = model.refresh()
        async let second: Void = model.refresh()
        _ = await (first, second)

        #expect(server.requests.count == 1)
        #expect(model.directory.search("").count == 1)
    }

    @Test func signOutDeletesStoredCredentialsAndSnapshot() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { _ in .init(status: 200, body: body) }
        let store = InMemoryCredentialStore(server.credentials)
        let model = AppModel(store: store, stubProtocols: [StubProtocol.self])
        await model.refresh()

        model.signOut()

        #expect(model.phase == .signedOut(server: server.credentials.server, notice: nil))
        #expect(model.directory.search("").isEmpty)
        #expect(store.stored == nil)
    }
}

@Suite struct KeychainCredentialStoreTests {
    @Test func savesLoadsAndDeletesOneItem() throws {
        let store = KeychainCredentialStore(service: "org.holdy.moorcat.tests.\(UUID().uuidString)")
        let credentials = StubServer { _ in .init(status: 200, body: Data()) }.credentials
        let other = Credentials(server: ServerURL(userInput: "other.example.org")!, token: credentials.token)

        #expect(try store.load() == nil)
        try store.save(credentials)
        #expect(try store.load() == credentials)
        try store.save(other)
        #expect(try store.load() == other)
        try store.delete()
        #expect(try store.load() == nil)
        try store.delete()
    }
}

final class InMemoryCredentialStore: CredentialStore {
    private let item: Mutex<Credentials?>

    init(_ credentials: Credentials? = nil) { item = Mutex(credentials) }

    var stored: Credentials? { item.withLock { $0 } }
    func load() throws -> Credentials? { stored }
    func save(_ credentials: Credentials) throws { item.withLock { $0 = credentials } }
    func delete() throws { item.withLock { $0 = nil } }
}

final class Counter: Sendable {
    private let count = Mutex(0)

    func next() -> Int {
        count.withLock { value in
            value += 1
            return value
        }
    }
}
