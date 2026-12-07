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
    }

    typealias Handler = @Sendable (URLRequest) throws -> Reply

    let host = "stub-\(UUID().uuidString.lowercased()).example"
    private let state: Mutex<(handler: Handler, requests: [URLRequest])>

    init(_ handler: @escaping Handler) {
        state = Mutex((handler, []))
        StubProtocol.register(self)
    }

    /// A server whose `GET /users/me` answers `me` and `GET /notes` answers `journal`, an empty
    /// journal unless told otherwise; `contacts` answers every other request, `contacts/:id/notes` too.
    convenience init(me: Data = Fixture.me,
                     journal: @escaping Handler = { _ in Reply(status: 200, body: Fixture.journal([])) },
                     contacts: @escaping Handler) {
        self.init { request in
            let path = request.url?.path() ?? ""
            if path.hasSuffix("/users/me") { return Reply(status: 200, body: me) }
            if path.hasSuffix("/api/v1/notes") { return try journal(request) }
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
        let handler = state.withLock { state in
            state.requests.append(request)
            return state.handler
        }
        return try handler(request)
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

    override func startLoading() {
        guard let url = request.url, let host = url.host(),
              let server = Self.servers.withLock({ $0[host] })
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        do {
            let reply = try server.respond(to: request)
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                           headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}
