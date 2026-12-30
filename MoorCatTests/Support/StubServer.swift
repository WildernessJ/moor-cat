import Foundation
import Synchronization
@testable import MoorCat

final class StubServer: Sendable {
    struct Reply: Sendable {
        var status: Int
        var body: Data
        var headers: [String: String] = ["Content-Type": "application/json"]

        static func jpeg(_ body: Data) -> Self {
            Reply(status: 200, body: body, headers: ["Content-Type": "image/jpeg"])
        }

        static func csv(_ body: Data) -> Self {
            Reply(status: 200, body: body, headers: ["Content-Type": "text/csv; charset=utf-8"])
        }
    }

    typealias Handler = @Sendable (URLRequest) throws -> Reply

    let host = "stub-\(UUID().uuidString.lowercased()).example"
    private let state: Mutex<(handler: Handler, requests: [URLRequest])>

    init(_ handler: @escaping Handler) {
        state = Mutex((handler, []))
        StubProtocol.register(self)
    }

    /// A server whose `GET /users/me` answers `me`, `GET /activities` answers `activities`,
    /// `GET /notes` answers `journal` and `GET /export` answers `export`, all empty unless told
    /// otherwise; `contacts` answers every other request, `contacts/:id/notes` too. The account has no
    /// birthday filter.
    convenience init(me: Data = Fixture.me,
                     activities: @escaping Handler = { _ in Reply(status: 200, body: Fixture.activities([])) },
                     journal: @escaping Handler = { _ in Reply(status: 200, body: Fixture.journal([])) },
                     export: @escaping Handler = { _ in .csv(Fixture.export()) },
                     contacts: @escaping Handler) {
        self.init { request in
            let path = request.url?.path() ?? ""
            if path.hasSuffix("/users/me") { return Reply(status: 200, body: me) }
            if path.hasSuffix("/users/birthday-circle-filter") { return Reply(status: 200, body: Fixture.birthdayFilter()) }
            if path.hasSuffix("/api/v1/activities") { return try activities(request) }
            if path.hasSuffix("/api/v1/notes") { return try journal(request) }
            if path.hasSuffix("/api/v1/export") { return try export(request) }
            return try contacts(request)
        }
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    var credentials: Credentials {
        Credentials(server: ServerURL(userInput: host)!, token: APIToken(userInput: Self.token)!)
    }

    func client() -> MeerkatClient {
        MeerkatClient(credentials: credentials, stubProtocols: [StubProtocol.self])
    }

    static let token = "meerkat_STUBSECRET0123456789abcdef"

    fileprivate func respond(to request: URLRequest) throws -> Reply {
        var request = request
        // URLSession hands a protocol the body as a stream; read it once so tests can see it.
        if request.httpBody == nil, let stream = request.httpBodyStream {
            request.httpBody = Self.read(stream)
        }
        let handler = state.withLock { state in
            state.requests.append(request)
            return state.handler
        }
        return try handler(request)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(buffer, count: count)
        }
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    private static let servers = Mutex<[String: StubServer]>([:])

    fileprivate static func register(_ server: StubServer) {
        servers.withLock { $0[server.host] = server }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    /// Replies go back on the thread that started loading, as URLProtocol requires.
    override func startLoading() {
        guard let url = request.url, let host = url.host(),
              let server = Self.servers.withLock({ $0[host] })
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let request = request
        nonisolated(unsafe) let thread = Thread.current
        let modes = [RunLoop.current.currentMode ?? .default].map(\.rawValue)
        DispatchQueue.global().async {
            let outcome = Outcome(url: url, result: Result { try server.respond(to: request) })
            self.perform(#selector(self.deliver), on: thread, with: outcome, waitUntilDone: false, modes: modes)
        }
    }

    @objc private func deliver(_ outcome: Outcome) {
        switch outcome.result {
        case .success(let reply):
            let response = HTTPURLResponse(url: outcome.url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                           headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

private final class Outcome: NSObject, Sendable {
    let url: URL
    let result: Result<StubServer.Reply, any Error>

    init(url: URL, result: Result<StubServer.Reply, any Error>) {
        self.url = url
        self.result = result
    }
}

extension StubServer {
    static let jwt = "eyJhbGciOiJIUzI1NiJ9.STUBJWT.c2lnbmF0dXJl"
    static let mintedToken = "meerkat_MINTEDSECRET0123456789abcdef"
    static let mintedID: UInt = 42

    static func path(_ request: URLRequest) -> String { request.url?.path() ?? "" }

    static func json(_ request: URLRequest) -> [String: Any] {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}

extension StubServer.Reply {
    static let loggedIn = Self(
        status: 200, body: Fixture.json(["language": "en", "date_format": "iso"]),
        headers: ["Content-Type": "application/json",
                  "Set-Cookie": "auth_token=\(StubServer.jwt); Path=/; Max-Age=345600; HttpOnly; SameSite=Lax"])

    static func minted(for request: URLRequest) -> Self {
        Self(status: 201, body: Fixture.json([
            "id": StubServer.mintedID, "name": StubServer.json(request)["name"] ?? "", "token": StubServer.mintedToken,
            "created_at": "2026-12-08T14:05:00Z", "last_used_at": NSNull(), "revoked_at": NSNull(),
        ]))
    }
}
