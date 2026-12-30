import Foundation
import Synchronization
import Testing
@testable import MoorCat

/// #145: the user approves the iPhone in a browser, and the app polls for its token.
@Suite @MainActor struct DeviceSignInTests {
    @Test func startNamesTheAppAndTheDeviceAndSendsNoSecret() async throws {
        let server = DeviceServer()
        let authorization = try await start(makeModel(server), server)

        #expect(authorization.server == server.stub.credentials.server)
        #expect(authorization.userCode == "BCDF-GHJK")
        #expect(authorization.approvalPage == URL(string: "https://crm.example.org/device"))
        #expect(authorization.approvalURL == URL(string: "https://crm.example.org/device?user_code=BCDF-GHJK"))
        let request = try #require(server.stub.requests.first)
        #expect(server.stub.requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(StubServer.path(request) == "/api/v1/device-auth")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let name = try #require(StubServer.json(request)["name"] as? String)
        #expect(name.hasPrefix("Moor Cat on iPhone 20"))
        #expect(name.count <= 100)
    }

    @Test func meerkat18IsUnsupported() async {
        let server = StubServer { _ in
            .init(status: 404, body: Data("404 page not found".utf8), headers: ["Content-Type": "text/plain"])
        }
        await #expect(throws: DeviceSignInError.unsupported) {
            try await MeerkatClient.startDeviceSignIn(server: server.credentials.server, tokenName: "Moor Cat",
                                                      stubProtocols: [StubProtocol.self])
        }
        let model = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        guard case .failed(let message) = await model.startDeviceSignIn(serverInput: server.host) else {
            Issue.record("started on Meerkat 1.8.0")
            return
        }
        #expect(message.contains("Meerkat 2.0 or later"))
        #expect(message.contains("address"))
    }

    @Test func aRefusedAddressSendsNothing() async {
        let server = DeviceServer()
        guard case .failed(let message) = await makeModel(server).startDeviceSignIn(serverInput: "http://\(server.stub.host)") else {
            Issue.record("started on a refused address")
            return
        }
        #expect(message == AppModel.serverAddressRule)
        #expect(server.stub.requests.isEmpty)
    }

    @Test(arguments: ["javascript:alert(1)", "ftp://crm.example.org/device", "https:///device", "/device", ""])
    func anApprovalAddressThatIsNoWebPageIsRefused(_ address: String) async {
        for key in ["verification_uri", "verification_uri_complete"] {
            let server = DeviceServer(started: [key: address])
            await #expect(throws: DeviceSignInError.meerkat(.unexpectedResponse(context: "device-auth"))) {
                try await MeerkatClient.startDeviceSignIn(server: server.stub.credentials.server, tokenName: "Moor Cat",
                                                          stubProtocols: [StubProtocol.self])
            }
        }
    }

    @Test(arguments: [(-1, 5), (0, 5), (5, 5), (10, 10), (86_400, 60)])
    func theIntervalStaysBetweenFiveSecondsAndAMinute(_ sent: Int, _ used: Int) async throws {
        let server = DeviceServer(started: ["interval": sent])
        #expect(try await start(makeModel(server), server).interval == .seconds(used))
    }

    @Test func approvalSignsInAndSignOutRevokesTheToken() async throws {
        let server = DeviceServer(polls: [.failure("authorization_pending"), .failure("authorization_pending"), .token])
        let store = InMemoryCredentialStore()
        let model = makeModel(server, store)

        let message = await model.finishDeviceSignIn(try await start(model, server))

        #expect(message == nil)
        #expect(model.phase == .signedIn(server: server.stub.credentials.server))
        let minted = MintedToken(id: StubServer.mintedID, name: "Moor Cat on iPhone")
        #expect(store.stored == Credentials(server: server.stub.credentials.server,
                                            token: APIToken(userInput: StubServer.mintedToken)!, origin: .minted(minted)))
        #expect(server.polls.map { StubServer.json($0)["device_code"] as? String }
            == Array(repeating: DeviceServer.deviceCode, count: 3))
        #expect(server.delays == [.seconds(5), .seconds(5), .seconds(5)])

        model.signOut()
        await model.revocation?.value
        #expect(server.revocations == ["/api/v1/api-tokens/\(StubServer.mintedID)"])
        #expect(store.stored == nil)
    }

    enum Interruption: CaseIterable { case slowDown, rateLimit, proxyRateLimit, offline, timeout }

    @Test(arguments: Interruption.allCases)
    func anInterruptionKeepsWaiting(_ interruption: Interruption) async throws {
        let (poll, pause): (DeviceServer.Poll, Duration) = switch interruption {
        case .slowDown: (.failure("slow_down"), .seconds(10))
        case .rateLimit: (.failure("RATE_LIMIT_EXCEEDED", status: 429), .seconds(10))
        case .proxyRateLimit: (.reply(.init(status: 429, body: Data("slow down".utf8))), .seconds(10))
        case .offline: (.lost(.notConnectedToInternet), .seconds(5))
        case .timeout: (.lost(.timedOut), .seconds(5))
        }
        let server = DeviceServer(polls: [poll, .failure("authorization_pending"), .token])
        let model = makeModel(server)

        let message = await model.finishDeviceSignIn(try await start(model, server))

        #expect(message == nil)
        #expect(model.phase == .signedIn(server: server.stub.credentials.server))
        #expect(server.delays == [.seconds(5), pause, .seconds(5)])
    }

    @Test(arguments: [
        ("access_denied", DeviceSignInError.denied),
        ("expired_token", .expired),
        ("DATABASE_ERROR", .meerkat(.server(code: "DATABASE_ERROR", message: "message"))),
    ])
    func aRefusalEndsTheWait(_ code: String, _ error: DeviceSignInError) async throws {
        let server = DeviceServer(polls: [.failure("authorization_pending"), .failure(code), .token])
        let store = InMemoryCredentialStore()
        let model = makeModel(server, store)

        let message = await model.finishDeviceSignIn(try await start(model, server))

        #expect(message == AppModel.message(for: error))
        #expect(server.polls.count == 2)
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
    }

    @Test func theWaitEndsWhenTheRequestExpires() async throws {
        let server = DeviceServer(started: ["expires_in": 0], polls: [.token])
        let model = makeModel(server)

        let message = await model.finishDeviceSignIn(try await start(model, server))

        #expect(message == AppModel.message(for: DeviceSignInError.expired))
        #expect(server.polls.isEmpty)
        #expect(model.phase == .signedOut(server: nil, notice: nil))
    }

    @Test(.timeLimit(.minutes(1))) func cancellingBetweenPollsChangesNothing() async throws {
        let server = DeviceServer(polls: [.token])
        let store = InMemoryCredentialStore()
        let (waiting, isWaiting) = AsyncStream.makeStream(of: Void.self)
        let model = AppModel(store: store, snapshotFolder: Sample.temporaryFolder(), stubProtocols: [StubProtocol.self],
                             devicePollDelay: { _ in
            isWaiting.yield()
            try await Task.sleep(for: .seconds(3600))
        })
        let authorization = try await start(model, server)

        let wait = Task { await model.finishDeviceSignIn(authorization) }
        for await _ in waiting { break }
        wait.cancel()

        #expect(await wait.value == nil)
        #expect(server.polls.isEmpty)
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
    }

    @Test(.timeLimit(.minutes(1))) func aTokenThatArrivesAfterTheCancelIsRevoked() async throws {
        let answer = DispatchSemaphore(value: 0)
        let (polled, isPolled) = AsyncStream.makeStream(of: Void.self)
        let server = DeviceServer(polls: [.token], beforePollReply: {
            isPolled.yield()
            answer.wait()
        })
        let store = InMemoryCredentialStore()
        let model = makeModel(server, store)
        let authorization = try await start(model, server)

        let wait = Task { await model.finishDeviceSignIn(authorization) }
        for await _ in polled { break }
        wait.cancel()
        answer.signal()

        #expect(await wait.value == nil)
        await model.revocation?.value
        #expect(server.revocations == ["/api/v1/api-tokens/\(StubServer.mintedID)"])
        #expect(server.stub.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.mintedToken)")
        #expect(model.phase == .signedOut(server: nil, notice: nil))
        #expect(store.stored == nil)
    }

    @Test func theDeviceCodeIsNeverPrinted() async throws {
        let server = DeviceServer()
        let authorization = try await start(makeModel(server), server)
        var dumped = ""
        dump(authorization, to: &dumped)
        for text in ["\(authorization)", String(describing: authorization), String(reflecting: authorization),
                     "\([authorization])", "\(AppModel.DeviceSignInStart.started(authorization))", dumped] {
            #expect(!text.contains(DeviceServer.deviceCode), "\(text)")
        }
    }

    private func start(_ model: AppModel, _ server: DeviceServer) async throws -> DeviceAuthorization {
        guard case .started(let authorization) = await model.startDeviceSignIn(serverInput: server.stub.host) else {
            throw NotStarted()
        }
        return authorization
    }

    private struct NotStarted: Error {}

    /// The model's delays return at once and are kept in `server.delays`.
    private func makeModel(_ server: DeviceServer, _ store: InMemoryCredentialStore = InMemoryCredentialStore()) -> AppModel {
        AppModel(store: store, snapshotFolder: Sample.temporaryFolder(), stubProtocols: [StubProtocol.self],
                 devicePollDelay: { server.record($0) })
    }
}

/// Meerkat 2.0's `/device-auth`: each poll takes the next of `polls`.
private final class DeviceServer: Sendable {
    enum Poll: Sendable {
        case failure(String, status: Int = 400)
        case reply(StubServer.Reply)
        case lost(URLError.Code)
        case token
    }

    static let deviceCode = "DEVICESECRET0123456789abcdef"

    let stub: StubServer
    private let recorded = Mutex<[Duration]>([])

    init(started changes: [String: any Sendable] = [:], polls: [Poll] = [], beforePollReply: @escaping @Sendable () -> Void = {}) {
        let started: [String: any Sendable] = [
            "device_code": Self.deviceCode, "user_code": "BCDF-GHJK",
            "verification_uri": "https://crm.example.org/device",
            "verification_uri_complete": "https://crm.example.org/device?user_code=BCDF-GHJK",
            "expires_in": 600, "interval": 5,
        ].merging(changes) { $1 }
        let count = Counter()
        stub = StubServer { request in
            switch (request.httpMethod, StubServer.path(request)) {
            case ("POST", "/api/v1/device-auth"):
                return .init(status: 200, body: Fixture.json(started))
            case ("POST", "/api/v1/device-auth/token"):
                beforePollReply()
                switch polls[count.next() - 1] {
                case .failure(let code, let status): return .init(status: status, body: Fixture.error(code))
                case .reply(let reply): return reply
                case .lost(let code): throw URLError(code)
                case .token:
                    return .init(status: 200, body: Fixture.json([
                        "id": StubServer.mintedID, "name": "Moor Cat on iPhone", "token": StubServer.mintedToken,
                        "created_at": "2026-12-30T12:00:00Z",
                    ]))
                }
            case ("DELETE", _):
                return .init(status: 200, body: Fixture.json(["message": "revoked"]))
            default:
                return .init(status: 200, body: Fixture.me)
            }
        }
    }

    var delays: [Duration] { recorded.withLock { $0 } }
    func record(_ delay: Duration) { recorded.withLock { $0.append(delay) } }

    var polls: [URLRequest] { stub.requests.filter { StubServer.path($0) == "/api/v1/device-auth/token" } }
    var revocations: [String] { stub.requests.filter { $0.httpMethod == "DELETE" }.map(StubServer.path) }
}
