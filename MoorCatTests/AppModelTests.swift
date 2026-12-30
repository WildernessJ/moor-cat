import Foundation
import Synchronization
import Testing
@testable import MoorCat

@Suite @MainActor struct AppModelTests {
    @Test func launchesSignedInOnlyWithStoredCredentials() {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        #expect(makeModel(InMemoryCredentialStore()).phase == .signedOut(server: nil, notice: nil))
        let model = makeModel(InMemoryCredentialStore(server.credentials))
        #expect(model.phase == .signedIn(server: server.credentials.server))
        #expect(server.requests.isEmpty)
    }

    @Test func signInStoresCredentialsTheServerAccepted() async {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        let store = InMemoryCredentialStore()
        let model = makeModel(store)

        let message = await model.signIn(serverInput: server.host, tokenInput: StubServer.token)

        #expect(message == nil)
        #expect(model.phase == .signedIn(server: server.credentials.server))
        #expect(store.stored == server.credentials)
    }

    @Test func failedVerifyStoresNothing() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("TOKEN_INVALID")) }
        let store = InMemoryCredentialStore()
        let model = makeModel(store)

        let message = await model.signIn(serverInput: server.host, tokenInput: StubServer.token)

        #expect(message == AppModel.message(for: .tokenRejected))
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
    }

    @Test func invalidInputSendsNoRequest() async {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        let model = makeModel(InMemoryCredentialStore())
        #expect(await model.signIn(serverInput: "http://\(server.host)", tokenInput: StubServer.token)
            == AppModel.serverAddressRule)
        #expect(await model.signIn(serverInput: "http://\(server.host)", identifier: "jason", password: "secret")
            == AppModel.serverAddressRule)
        #expect(await model.signIn(serverInput: server.host, tokenInput: "not-a-token") != nil)
        #expect(server.requests.isEmpty)
    }

    @Test func refreshLoadsTheSnapshot() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()

        #expect(model.directory.search("").map(\.firstName) == ["Alice"])
        #expect(model.snapshot != nil)
        #expect(model.refreshError == nil)
        #expect(!model.isRefreshing)
    }

    @Test func refreshKeepsTheAccountsFieldSettings() async {
        let me = Fixture.user(enabledFields: ["phones"], customFieldNames: ["Allergies"])
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(me: me, contacts: { _ in .init(status: 200, body: body) })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()

        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.phones], customFieldNames: ["Allergies"]))
    }

    @Test func failedUsersMeFailsTheWholeRefresh() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { request in
            request.url?.path().hasSuffix("/users/me") == true
                ? .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "boom"))
                : .init(status: 200, body: body)
        }
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()

        #expect(model.snapshot == nil)
        #expect(model.refreshError == .server(code: "INTERNAL_ERROR", message: "boom"))
    }

    @Test func tokenRejectedDuringRefreshSignsOutAndDeletesStoredToken() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("TOKEN_INVALID")) }
        let store = InMemoryCredentialStore(server.credentials)
        let model = makeModel(store)

        await model.refresh()

        #expect(model.phase == .signedOut(server: server.credentials.server,
                                          notice: AppModel.message(for: .tokenRejected)))
        #expect(store.stored == nil)
    }

    @Test func failedRefreshKeepsPreviousSnapshot() async {
        let calls = Counter()
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(contacts: { _ in
            calls.next() == 1
                ? .init(status: 200, body: body)
                : .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "boom"))
        })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()
        await model.refresh()

        #expect(model.directory.search("").map(\.firstName) == ["Alice"])
        #expect(model.refreshError == .server(code: "INTERNAL_ERROR", message: "boom"))
        #expect(model.phase == .signedIn(server: server.credentials.server))
    }

    @Test func failedFirstLoadIsDistinctFromAnEmptyDirectory() async {
        let calls = Counter()
        let server = StubServer(contacts: { _ in
            calls.next() == 1
                ? .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED"))
                : .init(status: 200, body: Fixture.page([], total: 0))
        })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()
        #expect(model.snapshot == nil)
        #expect(model.refreshError == .rateLimited)

        await model.refresh()
        #expect(model.snapshot != nil)
        #expect(model.refreshError == nil)
        #expect(model.directory.search("").isEmpty)
    }

    /// #26: Meerkat sends no Retry-After, so the app waits a minute before it starts a refresh
    /// by itself; a pull or Try Again still goes out.
    @Test func automaticRefreshWaitsAMinuteAfterA429() async {
        let calls = Counter()
        let server = StubServer(contacts: { _ in
            calls.next() == 1
                ? .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED"))
                : .init(status: 200, body: Fixture.page([], total: 0))
        })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refreshIfDue()
        #expect(model.refreshError == .rateLimited)
        let afterLimit = server.requests.count

        await model.refreshIfDue(now: .now.addingTimeInterval(30))
        #expect(server.requests.count == afterLimit, "no request within the minute")
        #expect(model.refreshError == .rateLimited)

        await model.refreshIfDue(now: .now.addingTimeInterval(AppModel.rateLimitPause + 1))
        #expect(model.refreshError == nil)
        #expect(model.snapshot != nil)
    }

    @Test func pullToRefreshIgnoresTheRateLimitPause() async {
        let calls = Counter()
        let server = StubServer(contacts: { _ in
            calls.next() == 1
                ? .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED"))
                : .init(status: 200, body: Fixture.page([], total: 0))
        })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refreshIfDue()
        await model.refresh()

        #expect(model.refreshError == nil)
        #expect(model.snapshot != nil)
    }

    @Test func otherFailuresDontPauseAutomaticRefresh() async {
        let calls = Counter()
        let server = StubServer(contacts: { _ in
            calls.next() == 1
                ? .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "boom"))
                : .init(status: 200, body: Fixture.page([], total: 0))
        })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refreshIfDue()
        await model.refreshIfDue()

        #expect(model.refreshError == nil)
    }

    @Test func unreachableServerKeepsTheSavedContactsAndNamesTheLikelyCause() async {
        let calls = Counter()
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { request in
            guard calls.next() <= 4 else { throw URLError(.timedOut) }
            let path = StubServer.path(request)
            if path.hasSuffix("/users/me") { return .init(status: 200, body: Fixture.me) }
            if path.hasSuffix("/activities") { return .init(status: 200, body: Fixture.activities([])) }
            if path.hasSuffix("/notes") { return .init(status: 200, body: Fixture.journal([])) }
            return .init(status: 200, body: body)
        }
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()
        await model.refresh()

        #expect(model.directory.search("").map(\.firstName) == ["Alice"])
        #expect(model.refreshError == .unreachable(.timedOut))
        #expect(AppModel.message(for: .unreachable(.timedOut)).contains("VPN"))
    }

    @Test func unreachableMessagesNameTheLikelyCause() {
        let offline = "This iPhone is offline."
        for code: URLError.Code in [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff] {
            #expect(AppModel.message(for: .unreachable(code)) == offline)
        }
        for code: URLError.Code in [.cannotFindHost, .dnsLookupFailed] {
            #expect(AppModel.message(for: .unreachable(code)).hasPrefix("Can't find the server."))
            #expect(AppModel.message(for: .unreachable(code)).contains("VPN"))
        }
        for code: URLError.Code in [.timedOut, .cannotConnectToHost] {
            #expect(AppModel.message(for: .unreachable(code)).hasPrefix("The server didn't answer."))
            #expect(AppModel.message(for: .unreachable(code)).contains("VPN"))
        }
        #expect(AppModel.message(for: .unreachable(.unknown))
            == "Can't reach the server. Check the address and your connection.")
        #expect(AppModel.message(for: .rateLimited).contains("Wait a minute"))
    }

    @Test func concurrentRefreshesShareOneRequestSet() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(contacts: { _ in
            Thread.sleep(forTimeInterval: 0.2)
            return .init(status: 200, body: body)
        })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        async let first: Void = model.refresh()
        async let second: Void = model.refresh()
        _ = await (first, second)

        #expect(server.requests.count == 4, "one /users/me and one page each of contacts, activities and notes")
        #expect(model.directory.search("").count == 1)
    }

    @Test func refreshKeepsTheJournalForOfflineUse() async throws {
        let offline = Mutex(false)
        let journal = Fixture.journal([
            Fixture.note(8, owner: nil, date: "2026-11-02T00:00:00Z", content: "Older"),
            Fixture.note(9, owner: nil, date: "2026-12-01T00:00:00Z", content: "Newer"),
        ])
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(journal: { _ in
            if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return .init(status: 200, body: journal)
        }, contacts: { _ in .init(status: 200, body: body) })
        let store = InMemoryCredentialStore(server.credentials)
        let folder = Sample.temporaryFolder()
        let first = makeModel(store, folder: folder)
        await first.refresh()
        #expect(first.snapshot?.journal.notes.map(\.content) == ["Newer", "Older"])

        offline.withLock { $0 = true }
        let relaunched = makeModel(store, folder: folder)
        await relaunched.refresh()

        #expect(relaunched.snapshot?.journal.notes.map(\.content) == ["Newer", "Older"])
        #expect(relaunched.refreshError == .unreachable(.notConnectedToInternet))
    }

    @Test func failedActivitiesKeepThePreviousSnapshot() async {
        let calls = Counter()
        let activities = Fixture.activities([Fixture.activity(9, title: "Kept", date: "2026-12-01T00:00:00Z")])
        let server = StubServer(activities: { _ in
            calls.next() == 1
                ? .init(status: 200, body: activities)
                : .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "boom"))
        }, contacts: { _ in .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1)) })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()
        let before = model.snapshot?.fetchedAt
        await model.refresh()

        #expect(model.directory.activities.map(\.title) == ["Kept"])
        #expect(model.snapshot?.fetchedAt == before)
        #expect(model.refreshError == .server(code: "INTERNAL_ERROR", message: "boom"))
    }

    @Test func failedJournalKeepsThePreviousSnapshot() async {
        let calls = Counter()
        let journal = Fixture.journal([Fixture.note(9, owner: nil, date: "2026-12-01T00:00:00Z", content: "Kept")])
        let server = StubServer(journal: { _ in
            calls.next() == 1
                ? .init(status: 200, body: journal)
                : .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "boom"))
        }, contacts: { _ in .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1)) })
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        await model.refresh()
        let before = model.snapshot?.fetchedAt
        await model.refresh()

        #expect(model.snapshot?.journal.notes.map(\.content) == ["Kept"])
        #expect(model.snapshot?.fetchedAt == before)
        #expect(model.refreshError == .server(code: "INTERNAL_ERROR", message: "boom"))
    }

    @Test func signOutDeletesStoredCredentialsAndSnapshot() async {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let store = InMemoryCredentialStore(server.credentials)
        let folder = Sample.temporaryFolder()
        let model = makeModel(store, folder: folder)
        await model.refresh()
        #expect(FileManager.default.fileExists(atPath: SnapshotFile(folder: folder).url.path()))

        model.signOut()

        #expect(model.phase == .signedOut(server: server.credentials.server, notice: nil))
        #expect(model.directory.search("").isEmpty)
        #expect(store.stored == nil)
        #expect(!FileManager.default.fileExists(atPath: SnapshotFile(folder: folder).url.path()))
    }

    @Test func launchWhileOfflineShowsTheSavedContactsAndTheirAge() async throws {
        let offline = Mutex(false)
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer { request in
            if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            let isMe = request.url?.path().hasSuffix("/users/me") == true
            return .init(status: 200, body: isMe ? Fixture.me : body)
        }
        let store = InMemoryCredentialStore(server.credentials)
        let folder = Sample.temporaryFolder()
        let first = makeModel(store, folder: folder)
        await first.refresh()
        let savedAt = try #require(first.snapshot?.fetchedAt)

        offline.withLock { $0 = true }
        let relaunched = makeModel(store, folder: folder)
        await relaunched.refresh()

        #expect(relaunched.directory.search("").map(\.firstName) == ["Alice"])
        #expect(relaunched.snapshot?.fetchedAt == savedAt)
        #expect(relaunched.refreshError == .unreachable(.notConnectedToInternet))
        #expect(relaunched.phase == .signedIn(server: server.credentials.server))
    }

    @Test func eachSuccessfulRefreshReplacesTheSavedContacts() async {
        let calls = Counter()
        let server = StubServer(contacts: { _ in
            switch calls.next() {
            case 1: .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1))
            case 2: .init(status: 200, body: Fixture.page([Fixture.contact(2, "Bob")], total: 1))
            default: throw URLError(.notConnectedToInternet)
            }
        })
        let store = InMemoryCredentialStore(server.credentials)
        let folder = Sample.temporaryFolder()
        let first = makeModel(store, folder: folder)
        await first.refresh()
        await first.refresh()

        let relaunched = makeModel(store, folder: folder)
        await relaunched.refresh()

        #expect(relaunched.directory.search("").map(\.firstName) == ["Bob"])
        #expect(relaunched.refreshError == .unreachable(.notConnectedToInternet))
    }

    @Test(arguments: [true, false])
    func anotherAccountNeverSeesThePreviousContacts(sameServer: Bool) async throws {
        let oldServer = StubServer { request in
            if request.url?.path().hasSuffix("users/me") == true { return .init(status: 200, body: Fixture.me) }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)" {
                return .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1))
            }
            throw URLError(.notConnectedToInternet)
        }
        let newServer = sameServer ? oldServer : StubServer { request in
            if request.url?.path().hasSuffix("users/me") == true { return .init(status: 200, body: Fixture.me) }
            throw URLError(.notConnectedToInternet)
        }
        let folder = Sample.temporaryFolder()
        let model = makeModel(InMemoryCredentialStore(oldServer.credentials), folder: folder)
        await model.refresh()
        #expect(model.directory.search("").map(\.firstName) == ["Alice"])

        model.signOut()
        let message = await model.signIn(serverInput: newServer.host,
                                         tokenInput: sameServer ? "meerkat_ANOTHERTOKEN42" : StubServer.token)
        #expect(message == nil)
        let late = Sample.snapshot(Directory(people: [Sample.person(1, "Alice")], rows: []))
        try await SnapshotFile(folder: folder).save(late, key: SnapshotKey(oldServer.credentials))
        await model.refresh()

        #expect(model.snapshot == nil)
        #expect(model.directory.search("").isEmpty)
        #expect(model.refreshError == .unreachable(.notConnectedToInternet))
    }

    @Test(arguments: Damage.allCases)
    func unreadableSavedFileIsDiscardedAndTheNetworkCopyShows(_ damage: Damage) async throws {
        let calls = Counter()
        let server = StubServer(contacts: { _ in
            guard calls.next() > 1 else { throw URLError(.notConnectedToInternet) }
            return .init(status: 200, body: Fixture.page([Fixture.contact(2, "Bob")], total: 1))
        })
        let folder = Sample.temporaryFolder()
        let file = SnapshotFile(folder: folder)
        try await file.save(Sample.snapshot(), key: SnapshotKey(server.credentials))
        try damage.apply(to: try Data(contentsOf: file.url)).write(to: file.url)
        let model = makeModel(InMemoryCredentialStore(server.credentials), folder: folder)

        await model.refresh()
        #expect(model.snapshot == nil)
        #expect(model.refreshError == .unreachable(.notConnectedToInternet))
        #expect(!FileManager.default.fileExists(atPath: file.url.path()))

        await model.refresh()
        #expect(model.directory.search("").map(\.firstName) == ["Bob"])
        #expect(model.refreshError == nil)
    }

    @Test func signOutRemovesSavedPhotos() async throws {
        let server = photoServer { _ in [Fixture.contact(1, "Alice", photo: "a1_photo.jpg")] }
        let folder = Sample.temporaryFolder()
        let model = makeModel(InMemoryCredentialStore(server.credentials), folder: folder)
        await model.refresh()
        let alice = try #require(model.directory.people.first)
        #expect(await model.fullPhoto(for: alice)?.data == Fixture.jpeg(1))
        #expect(savedFiles(folder).count == 1)

        model.signOut()

        #expect(!FileManager.default.fileExists(atPath: PhotoStore.folder(in: folder).path()))
    }

    @Test func signedOutModelReturnsNoPhoto() async throws {
        let server = photoServer { _ in [Fixture.contact(1, "Alice", photo: "a1_photo.jpg")] }
        let model = makeModel(InMemoryCredentialStore(server.credentials))
        await model.refresh()
        let alice = try #require(model.directory.people.first)

        model.signOut()

        #expect(await model.fullPhoto(for: alice) == nil)
        #expect(server.requests.filter(isPhotoRequest).isEmpty)
    }

    @Test func rejectedPhotoRequestKeepsTheSession() async throws {
        let contacts = Fixture.page([Fixture.contact(1, "Alice", photo: "a1_photo.jpg")], total: 1)
        let server = StubServer(contacts: { request in
            isPhotoRequest(request)
                ? .init(status: 401, body: Fixture.error("TOKEN_INVALID"))
                : .init(status: 200, body: contacts)
        })
        let store = InMemoryCredentialStore(server.credentials)
        let model = makeModel(store)
        await model.refresh()
        let alice = try #require(model.directory.people.first)

        #expect(await model.fullPhoto(for: alice) == nil)
        #expect(model.phase == .signedIn(server: server.credentials.server))
        #expect(store.stored == server.credentials)
    }

    @Test func refreshPrunesPhotosOfChangedContacts() async throws {
        let refreshes = Counter()
        let server = photoServer { _ in
            [Fixture.contact(1, "Alice", photo: refreshes.next() == 1 ? "a1_photo.jpg" : "a2_photo.jpg")]
        }
        let folder = Sample.temporaryFolder()
        let model = makeModel(InMemoryCredentialStore(server.credentials), folder: folder)
        await model.refresh()
        _ = await model.fullPhoto(for: try #require(model.directory.people.first))
        #expect(savedFiles(folder).count == 1)

        await model.refresh()

        #expect(model.directory.people.first?.photo == PhotoRef(meerkat: "a2_photo.jpg"))
        #expect(savedFiles(folder).isEmpty)
    }

    @Test func damagedSnapshotKeepsPhotos() async throws {
        let offline = Mutex(false)
        let server = photoServer { _ in
            if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return [Fixture.contact(1, "Alice", photo: "a1_photo.jpg")]
        }
        let store = InMemoryCredentialStore(server.credentials)
        let folder = Sample.temporaryFolder()
        let first = makeModel(store, folder: folder)
        await first.refresh()
        let alice = try #require(first.directory.people.first)
        _ = await first.fullPhoto(for: alice)
        let file = SnapshotFile(folder: folder)
        try Damage.flippedByte.apply(to: try Data(contentsOf: file.url)).write(to: file.url)

        offline.withLock { $0 = true }
        let relaunched = makeModel(store, folder: folder)
        await relaunched.refresh()

        #expect(relaunched.snapshot == nil)
        #expect(!FileManager.default.fileExists(atPath: file.url.path()))
        #expect(await relaunched.fullPhoto(for: alice)?.data == Fixture.jpeg(1))
        #expect(server.requests.filter(isPhotoRequest).count == 1, "the photo came from disk")
    }
}

@Suite @MainActor struct PasswordSessionTests {
    private let minted = MintedToken(id: StubServer.mintedID, name: "Moor Cat 2026-12-08 14:05")

    private func meerkat(revoke: @escaping StubServer.Handler = { _ in
        .init(status: 200, body: Fixture.json(["message": "revoked"]))
    }) -> StubServer {
        StubServer { request in
            let path = StubServer.path(request)
            if path.hasSuffix("/login") { return .loggedIn }
            if request.httpMethod == "POST" && path.hasSuffix("/api-tokens") { return .minted(for: request) }
            if request.httpMethod == "DELETE" { return try revoke(request) }
            return .init(status: 200, body: Fixture.me)
        }
    }

    private func mintedCredentials(on server: StubServer) -> Credentials {
        Credentials(server: server.credentials.server, token: APIToken(userInput: StubServer.mintedToken)!,
                    origin: .minted(minted))
    }

    private func deletes(_ server: StubServer) -> [String] {
        server.requests.filter { $0.httpMethod == "DELETE" }.map(StubServer.path)
    }

    @Test func passwordSignInKeepsOnlyTheTokenItMade() async throws {
        let server = meerkat()
        let store = InMemoryCredentialStore()
        let model = makeModel(store)

        let message = await model.signIn(serverInput: server.host, identifier: "jason", password: "secret")

        #expect(message == nil)
        #expect(model.phase == .signedIn(server: server.credentials.server))
        let stored = try #require(store.stored)
        #expect(stored.token == APIToken(userInput: StubServer.mintedToken))
        guard case .minted(let token) = stored.origin else { Issue.record("stored as pasted"); return }
        #expect(token.id == StubServer.mintedID)
        #expect(token.name.hasPrefix("Moor Cat on iPhone 20"))
    }

    @Test func wrongPasswordStoresNothing() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("INVALID_CREDENTIALS")) }
        let store = InMemoryCredentialStore()
        let model = makeModel(store)

        let message = await model.signIn(serverInput: server.host, identifier: "jason", password: "wrong")

        #expect(message == AppModel.message(for: .wrongPassword))
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
    }

    @Test func passwordSignInToAServerBefore18DeletesTheTokenItMade() async {
        let server = StubServer { request in
            let path = StubServer.path(request)
            if path.hasSuffix("/login") { return .loggedIn }
            if request.httpMethod == "POST" && path.hasSuffix("/api-tokens") { return .minted(for: request) }
            if request.httpMethod == "DELETE" { return .init(status: 200, body: Fixture.json(["message": "revoked"])) }
            return .init(status: 200, body: Fixture.meBefore18)
        }
        let store = InMemoryCredentialStore()
        let model = makeModel(store)

        let message = await model.signIn(serverInput: server.host, identifier: "jason", password: "secret")

        #expect(message == AppModel.message(for: .serverTooOld))
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
        #expect(deletes(server) == ["/api/v1/api-tokens/\(StubServer.mintedID)"])
    }

    @Test func pastedTokenOnAServerBefore18StoresNothing() async {
        let server = StubServer { _ in .init(status: 200, body: Fixture.meBefore18) }
        let store = InMemoryCredentialStore()
        let model = makeModel(store)

        let message = await model.signIn(serverInput: server.host, tokenInput: StubServer.token)

        #expect(message == AppModel.message(for: .serverTooOld))
        #expect(store.stored == nil)
    }

    @Test func emptyPasswordSendsNoRequest() async {
        let server = meerkat()
        let model = makeModel(InMemoryCredentialStore())
        #expect(await model.signIn(serverInput: server.host, identifier: "jason", password: "") != nil)
        #expect(server.requests.isEmpty)
    }

    @Test func tokenTheKeychainRefusesIsRevoked() async {
        let server = meerkat()
        let model = makeModel(InMemoryCredentialStore(failSave: true))

        let message = await model.signIn(serverInput: server.host, identifier: "jason", password: "secret")

        #expect(message == "Moor Cat couldn't save the token in the Keychain.")
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(deletes(server) == ["/api/v1/api-tokens/\(StubServer.mintedID)"])
    }

    @Test func signOutLeavesAtOnceThenRevokesTheTokenItMade() async {
        let server = meerkat()
        let store = InMemoryCredentialStore(mintedCredentials(on: server))
        let model = makeModel(store)

        model.signOut()
        #expect(model.phase == .signedOut(server: server.credentials.server, notice: nil))
        #expect(store.stored == nil)

        await model.revocation?.value
        #expect(deletes(server) == ["/api/v1/api-tokens/\(StubServer.mintedID)"])
        #expect(model.phase == .signedOut(server: server.credentials.server, notice: nil))
    }

    @Test func signOutLeavesAPastedTokenOnTheServer() async {
        let server = meerkat()
        let model = makeModel(InMemoryCredentialStore(server.credentials))

        model.signOut()
        await model.revocation?.value

        #expect(server.requests.isEmpty)
    }

    @Test func offlineSignOutNamesTheTokenLeftOnTheServer() async {
        let server = meerkat(revoke: { _ in throw URLError(.notConnectedToInternet) })
        let store = InMemoryCredentialStore(mintedCredentials(on: server))
        let model = makeModel(store)

        model.signOut()
        await model.revocation?.value

        #expect(model.phase == .signedOut(server: server.credentials.server, notice: AppModel.unrevokedNotice(minted)))
        #expect(store.stored == nil)
    }

    @Test func lateRevokeFailureLeavesTheNextSessionAlone() async {
        let gate = DispatchSemaphore(value: 0)
        let server = meerkat(revoke: { _ in
            gate.wait()
            throw URLError(.notConnectedToInternet)
        })
        let model = makeModel(InMemoryCredentialStore(mintedCredentials(on: server)))

        model.signOut()
        #expect(await model.signIn(serverInput: server.host, tokenInput: StubServer.token) == nil)
        gate.signal()
        await model.revocation?.value

        #expect(model.phase == .signedIn(server: server.credentials.server))
    }

    @Test func rejectedTokenDuringRefreshIsNotRevoked() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("TOKEN_INVALID")) }
        let model = makeModel(InMemoryCredentialStore(mintedCredentials(on: server)))

        await model.refresh()
        await model.revocation?.value

        #expect(model.phase == .signedOut(server: server.credentials.server,
                                          notice: AppModel.message(for: .tokenRejected)))
        #expect(deletes(server).isEmpty)
    }
}

/// A server that answers `contacts` with one page of what `contacts` returns, and every photo
/// request with `Fixture.jpeg(1)`.
private func photoServer(
    contacts: @escaping @Sendable (URLRequest) throws -> [[String: Any]]
) -> StubServer {
    StubServer(contacts: { request in
        if isPhotoRequest(request) { return .jpeg(Fixture.jpeg(1)) }
        let page = try contacts(request)
        return .init(status: 200, body: Fixture.page(page, total: page.count))
    })
}

private func isPhotoRequest(_ request: URLRequest) -> Bool {
    request.url?.path().hasSuffix("/profile_picture") == true
}

@MainActor private func makeModel(_ store: InMemoryCredentialStore, folder: URL = Sample.temporaryFolder()) -> AppModel {
    AppModel(store: store, snapshotFolder: folder, stubProtocols: [StubProtocol.self])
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
    private let failSave: Bool

    init(_ credentials: Credentials? = nil, failSave: Bool = false) {
        item = Mutex(credentials)
        self.failSave = failSave
    }

    var stored: Credentials? { item.withLock { $0 } }
    func load() throws -> Credentials? { stored }
    func save(_ credentials: Credentials) throws {
        if failSave { throw KeychainError(status: errSecInteractionNotAllowed) }
        item.withLock { $0 = credentials }
    }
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

@Suite @MainActor struct SignInAddressTests {
    @Test func aRefusedAddressNamesTheRule() {
        #expect(AppModel.serverAddressRule
            == "Use an https:// address, or http:// for a server on your local network or Tailscale.")
    }

    @Test func theUnencryptedWarningNamesTheSecretAndWhoCanReadIt() {
        let confirmation = SignInView.unencryptedConfirmation(secret: "password")
        #expect(confirmation.title == "Sign in without encryption?")
        #expect(confirmation.message == "This address starts with http://, so Moor Cat sends your password "
            + "and your contacts without encryption. A device on a network between this iPhone and the server "
            + "can read them, unless a VPN such as Tailscale encrypts the connection. "
            + "Use an https:// address if your server has one.")
    }
}
