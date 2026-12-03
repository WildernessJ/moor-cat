import Foundation

/// The https base URL of a Meerkat server. The client appends `/api/v1` itself.
struct ServerURL: Hashable, Sendable {
    let url: URL

    /// Accepts "meerkat.example.org", "https://meerkat.example.org/" and a pasted
    /// ".../api/v1". Rejects http, credentials in the URL, a query or a fragment.
    init?(userInput: String) {
        var text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil
        else { return nil }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased().hasSuffix("/api/v1") { path.removeLast("/api/v1".count) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.scheme = "https"
        parts.path = path
        guard let url = parts.url else { return nil }
        self.url = url
    }
}

/// A pasted Meerkat API token. Prints redacted, so interpolating one into a log leaks nothing.
struct APIToken: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable {
    fileprivate let secret: String

    init?(userInput: String) {
        let text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("meerkat_"), text.count > "meerkat_".count,
              !text.contains(where: \.isWhitespace)
        else { return nil }
        secret = text
    }

    var description: String { "meerkat_<redacted>" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// Stored in the Keychain as one item, so the URL and token cannot get out of step.
/// Decoding re-validates both values.
struct Credentials: Hashable, Sendable, Codable {
    let server: ServerURL
    let token: APIToken

    private enum CodingKeys: String, CodingKey { case server, token }

    init(server: ServerURL, token: APIToken) {
        self.server = server
        self.token = token
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let server = ServerURL(userInput: try c.decode(String.self, forKey: .server)),
              let token = APIToken(userInput: try c.decode(String.self, forKey: .token))
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath,
                                                    debugDescription: "invalid stored credentials"))
        }
        self.init(server: server, token: token)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(server.url.absoluteString, forKey: .server)
        try c.encode(token.secret, forKey: .token)
    }
}

/// Everything a request can fail with, classified for the UI.
enum MeerkatError: Error, Equatable, Sendable {
    /// Meerkat's own 401 codes. A proxy's 401 has no Meerkat envelope and is `.notMeerkat`.
    case tokenRejected
    case notFound
    /// Meerkat sends no Retry-After.
    case rateLimited
    /// An answer, but not Meerkat's: a plain-text 404, a proxy's HTML page. Usually a wrong URL.
    case notMeerkat(httpStatus: Int)
    case server(code: String, message: String)
    /// No answer: offline, DNS, TLS, timeout.
    case unreachable(URLError.Code)
    /// Meerkat JSON that did not decode. `context` is the coding path, never the body.
    case unexpectedResponse(context: String)
}

/// Read-only Meerkat API client.
struct MeerkatClient: Sendable {
    private let credentials: Credentials
    private let session: URLSession

    /// Meerkat's AuthMiddleware prefers an `auth_token` cookie over the Bearer header, so a
    /// stored cookie would turn a good token into 401 (issue #1).
    static func sessionConfiguration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        return c
    }

    /// `stubProtocols` is the test seam: it can add URLProtocol classes, not change cookie policy.
    init(credentials: Credentials, stubProtocols: [AnyClass] = []) {
        let configuration = Self.sessionConfiguration()
        configuration.protocolClasses = stubProtocols + (configuration.protocolClasses ?? [])
        self.credentials = credentials
        session = URLSession(configuration: configuration)
    }

    var sessionConfiguration: URLSessionConfiguration { session.configuration }

    /// `GET /users/me`: proves the URL is a Meerkat server and the token is good.
    func verify() async throws(MeerkatError) {
        _ = try await get("users/me", query: [], as: WireMe.self)
    }

    /// Every contact, archived included so links to archived people resolve, with its outgoing
    /// relationship rows. Returns only when every page succeeded.
    func directory() async throws(MeerkatError) -> Directory {
        var contacts: [WireContact] = []
        var page = 1
        while true {
            let result = try await get("contacts", query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "limit", value: String(Self.pageSize)),
                URLQueryItem(name: "sort", value: "id"),
                URLQueryItem(name: "order", value: "asc"),
                URLQueryItem(name: "include_archived", value: "true"),
                URLQueryItem(name: "includes", value: "relationships"),
                URLQueryItem(name: "fields", value: Self.contactFields),
            ], as: WireContactPage.self)
            let batch = result.contacts ?? []
            contacts += batch
            // An empty page also ends the loop: the total can shrink while we page.
            guard !batch.isEmpty, contacts.count < result.total else { break }
            page += 1
        }
        return Directory(
            people: contacts.map(Person.init(wire:)),
            rows: contacts.flatMap { ($0.relationships ?? []).map(RelationshipRow.init(wire:)) }
        )
    }

    private static let pageSize = 100
    private static let contactFields =
        "ID,firstname,lastname,nickname,birthday,archived,photo_thumbnail,emails,phones"

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem], as _: T.Type)
        async throws(MeerkatError) -> T {
        var url = credentials.server.url.appending(path: "api/v1/\(path)")
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(credentials.token.secret)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw .unreachable(error.code)
        } catch {
            throw .unreachable(.unknown)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard (200..<300).contains(status) else {
            guard let envelope = try? JSONDecoder().decode(WireErrorEnvelope.self, from: data) else {
                throw .notMeerkat(httpStatus: status)
            }
            switch envelope.error.code {
            case "UNAUTHORIZED", "TOKEN_INVALID", "TOKEN_EXPIRED": throw .tokenRejected
            case "NOT_FOUND": throw .notFound
            case "RATE_LIMIT_EXCEEDED": throw .rateLimited
            default: throw .server(code: envelope.error.code, message: envelope.error.message)
            }
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
            throw .notMeerkat(httpStatus: status)
        } catch let error as DecodingError {
            throw .unexpectedResponse(context: Self.codingPath(of: error))
        } catch {
            throw .unexpectedResponse(context: "")
        }
    }

    private static func codingPath(of error: DecodingError) -> String {
        let path: [any CodingKey]
        switch error {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): path = c.codingPath
        case .keyNotFound(let key, let c): path = c.codingPath + [key]
        @unknown default: path = []
        }
        return path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }
}

// Wire types stay private to this file: everything leaves as domain types.

private struct WireContactPage: Decodable {
    let contacts: [WireContact]?
    let total: Int
}

private struct WireContact: Decodable {
    let ID: UInt
    let firstname: String
    let lastname: String
    let nickname: String
    let birthday: String
    let archived: Bool
    let photo_thumbnail: String?
    let emails: [WireValue]?
    let phones: [WireValue]?
    let relationships: [WireRelationship]?
}

private struct WireValue: Decodable { let value: String }

private struct WireRelationship: Decodable {
    let ID: UInt
    let name: String
    let type: String
    let birthday: String
    let contact_id: UInt
    let related_contact_id: UInt?
}

private struct WireMe: Decodable { let username: String }

private struct WireErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String
    }
    let error: Body
}

private extension Person {
    init(wire: WireContact) {
        self.init(
            id: ContactID(rawValue: wire.ID),
            firstName: wire.firstname,
            lastName: wire.lastname,
            nickname: wire.nickname,
            birthday: PartialDate(meerkat: wire.birthday),
            isArchived: wire.archived,
            thumbnailJPEG: wire.photo_thumbnail.flatMap { dataURL in
                dataURL.split(separator: ",", maxSplits: 1).last.flatMap { Data(base64Encoded: String($0)) }
            },
            emails: (wire.emails ?? []).map(\.value),
            phones: (wire.phones ?? []).map(\.value)
        )
    }
}

private extension RelationshipRow {
    init(wire: WireRelationship) {
        self.init(
            id: wire.ID,
            owner: ContactID(rawValue: wire.contact_id),
            label: wire.type,
            linked: wire.related_contact_id.flatMap { $0 == 0 ? nil : ContactID(rawValue: $0) },
            name: wire.name,
            birthday: PartialDate(meerkat: wire.birthday)
        )
    }
}
