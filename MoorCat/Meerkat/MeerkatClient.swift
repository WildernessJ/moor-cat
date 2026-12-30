import CryptoKit
import Foundation

struct ServerURL: Hashable, Sendable {
    let url: URL

    init?(userInput: String) {
        var text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty,
              scheme == "https" || (scheme == "http" && Self.isLocal(host: host)),
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil
        else { return nil }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased().hasSuffix("/api/v1") { path.removeLast("/api/v1".count) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.scheme = scheme
        parts.path = path
        guard let url = parts.url else { return nil }
        self.url = url
    }

    var isEncrypted: Bool { url.scheme == "https" }

    /// Whether plain HTTP to `host` (as `URLComponents.host` gives it) stays on the local network
    /// or Tailscale, and App Transport Security lets it through (ADR-0017).
    static func isLocal(host: String) -> Bool {
        let host = host.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") {
            let literal = host.dropFirst().dropLast().prefix { $0 != "%" }
            var address = in6_addr()
            guard inet_pton(AF_INET6, String(literal), &address) == 1 else { return false }
            let (first, second) = (address.__u6_addr.__u6_addr8.0, address.__u6_addr.__u6_addr8.1)
            return first & 0xFE == 0xFC || (first == 0xFE && second & 0xC0 == 0x80)
        }
        if let octets = ipv4Octets(host) {
            switch (octets[0], octets[1]) {
            case (10, _), (172, 16...31), (192, 168), (169, 254), (100, 64...127): return true
            default: return false
            }
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy(isHostLabel) else { return false }
        return labels.count == 1 ? labels[0].first?.isLetter == true : labels.last == "local"
    }

    /// Four dotted decimal octets, without leading zeros: no shorthand or octal forms.
    private static func ipv4Octets(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { part -> Int? in
            guard (1...3).contains(part.count), part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  part == "0" || !part.hasPrefix("0") else { return nil }
            return Int(part).flatMap { $0 <= 255 ? $0 : nil }
        }
        return octets.count == 4 ? octets : nil
    }

    private static func isHostLabel(_ label: Substring) -> Bool {
        (1...63).contains(label.count) && label.first != "-" && label.last != "-"
            && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}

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

struct MintedToken: Hashable, Sendable, Codable {
    let id: UInt
    let name: String

    static func name(signedInAt date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "Moor Cat on iPhone %04d-%02d-%02d %02d:%02d",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}

enum TokenOrigin: Hashable, Sendable {
    case pasted
    case minted(MintedToken)
}

struct Credentials: Hashable, Sendable, Codable {
    let server: ServerURL
    let token: APIToken
    let origin: TokenOrigin

    private enum CodingKeys: String, CodingKey { case server, token, minted }

    init(server: ServerURL, token: APIToken, origin: TokenOrigin = .pasted) {
        self.server = server
        self.token = token
        self.origin = origin
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let server = ServerURL(userInput: try c.decode(String.self, forKey: .server)),
              let token = APIToken(userInput: try c.decode(String.self, forKey: .token))
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath,
                                                    debugDescription: "invalid stored credentials"))
        }
        let minted = try c.decodeIfPresent(MintedToken.self, forKey: .minted)
        self.init(server: server, token: token, origin: minted.map(TokenOrigin.minted) ?? .pasted)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(server.url.absoluteString, forKey: .server)
        try c.encode(token.secret, forKey: .token)
        if case .minted(let minted) = origin { try c.encode(minted, forKey: .minted) }
    }

    /// A key only these credentials give: the token is the secret and the server URL the salt,
    /// so the same token on another server gives another key. The token never leaves this file.
    func derivedKey(info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(token.secret.utf8)),
                               salt: Data(server.url.absoluteString.utf8),
                               info: Data(info.utf8), outputByteCount: 32)
    }
}

enum MeerkatError: Error, Equatable, Sendable {
    /// Meerkat's own 401 codes. A proxy's 401 has no Meerkat envelope and is `.notMeerkat`.
    case tokenRejected
    case notFound
    /// Meerkat sends no Retry-After.
    case rateLimited
    case notMeerkat(httpStatus: Int)
    case server(code: String, message: String)
    case unreachable(URLError.Code)
    case unexpectedResponse(context: String)
    /// Older than Meerkat 1.8.0, the oldest release Moor Cat supports (ADR-0012).
    case serverTooOld
}

struct PasswordLogin: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let identifier: String
    fileprivate let password: String

    init?(identifier: String, password: String) {
        let identifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty, !password.isEmpty else { return nil }
        self.identifier = identifier
        self.password = password
    }

    var description: String { "PasswordLogin(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

enum SignInError: Error, Equatable, Sendable {
    case wrongPassword
    case lockedOut(until: Date)
    case noSessionCookie
    case mintFailed(MeerkatError)
    case meerkat(MeerkatError)
}

/// One sign-in that waits for the user to approve it in a browser (Meerkat 2.0, `POST /device-auth`).
/// The device code gets the token, so it stays in this file and in memory.
struct DeviceAuthorization: Identifiable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable {
    let server: ServerURL
    fileprivate let deviceCode: String
    let userCode: String
    /// The approval page, where the user types the code.
    let approvalPage: URL
    /// The approval page with the code filled in.
    let approvalURL: URL
    let expiresAt: Date
    let interval: Duration

    var id: String { userCode }

    /// Nil when the reply gives no code, or an address that a browser can't open. Meerkat refuses polls
    /// closer than 5 seconds apart, and a longer pause than a minute would look like a hang.
    fileprivate init?(server: ServerURL, wire: WireDeviceAuthorization, now: Date) {
        guard !wire.device_code.isEmpty, !wire.user_code.isEmpty,
              let page = Self.webURL(wire.verification_uri),
              let complete = Self.webURL(wire.verification_uri_complete)
        else { return nil }
        self.server = server
        deviceCode = wire.device_code
        userCode = wire.user_code
        approvalPage = page
        approvalURL = complete
        expiresAt = now.addingTimeInterval(TimeInterval(wire.expires_in))
        interval = .seconds(min(max(wire.interval, 5), 60))
    }

    private static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased()),
              url.host()?.isEmpty == false
        else { return nil }
        return url
    }

    var description: String { "DeviceAuthorization(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

enum DeviceSignInPoll: Sendable {
    case pending
    /// Polled too soon, or a 429: wait longer than the interval before the next poll.
    case slowDown
    case approved(Credentials)
}

enum DeviceSignInError: Error, Equatable, Sendable {
    /// The server has no device sign-in: Meerkat before 2.0, or no Meerkat at all.
    case unsupported
    case denied
    /// Also a request that already gave its token.
    case expired
    case meerkat(MeerkatError)
}

/// A new account password, checked for what the app can know. Meerkat judges its strength.
struct PasswordChange: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    enum Problem: Error, Equatable {
        case incomplete, confirmationDiffers, sameAsCurrent
    }

    fileprivate let current: String
    fileprivate let new: String

    init(current: String, new: String, confirmation: String) throws(Problem) {
        guard !current.isEmpty, !new.isEmpty, !confirmation.isEmpty else { throw .incomplete }
        guard new == confirmation else { throw .confirmationDiffers }
        guard new != current else { throw .sameAsCurrent }
        self.current = current
        self.new = new
    }

    var description: String { "PasswordChange(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

enum PasswordChangeError: Error, Equatable, Sendable {
    /// Also every change on an account that signs in only with single sign-on: it has no password,
    /// and Meerkat's answer is the same.
    case wrongCurrent
    case failed(SendFailure)
}

struct MeerkatClient: Sendable {
    let credentials: Credentials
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

    init(credentials: Credentials, stubProtocols: [AnyClass] = []) {
        self.credentials = credentials
        session = Self.session(stubProtocols: stubProtocols)
    }

    private static func session(stubProtocols: [AnyClass]) -> URLSession {
        let configuration = sessionConfiguration()
        configuration.protocolClasses = stubProtocols + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }

    var sessionConfiguration: URLSessionConfiguration { session.configuration }

    /// Also refuses a server older than Meerkat 1.8.0.
    func verify() async throws(MeerkatError) {
        _ = try await storedFieldSettings()
    }

    /// The app's one download. One request at a time, because Meerkat's rate limit counts them
    /// all; the first failed request throws, so no caller gets half a snapshot.
    func snapshot() async throws(MeerkatError) -> Snapshot {
        let stored = try await storedFieldSettings()
        let birthdayFilter = stored.release == .v2 ? try await birthdayFilter() : .all
        let contacts = try await contacts()
        let activities = try await activities()
        let journal = try await journal()
        let export = stored.release == .v2 ? try await export() : nil
        let lifeEvents = try export.map(Self.lifeEvents) ?? [:]
        let directory = Directory(
            people: contacts.map { Person(wire: $0, lifeEvents: lifeEvents[ContactID(rawValue: $0.ID)] ?? .empty) },
            rows: contacts.flatMap { ($0.relationships ?? []).map(RelationshipRow.init(wire:)) },
            activities: activities,
            gifts: try export.map(Self.gifts) ?? []
        )
        return Snapshot(directory: directory, journal: journal,
                        fieldSettings: FieldSettings(stored, birthdayFilter: birthdayFilter), fetchedAt: .now)
    }

    /// Meerkat added `hide_empty_contact_fields` in 1.8.0, with no `omitempty`: every reply from
    /// 1.8.0 has it, and Meerkat reports no version (ADR-0012). 2.0 added `hidden_contact_tabs` the
    /// same way (ADR-0023).
    func storedFieldSettings() async throws(MeerkatError) -> StoredFieldSettings {
        let me = try await get("users/me", query: [], as: WireMe.self)
        guard let hidesEmpty = me.hide_empty_contact_fields else { throw .serverTooOld }
        return StoredFieldSettings(release: me.hidden_contact_tabs == nil ? .v1 : .v2, enabled: me.enabled_contact_fields,
                                   customFieldNames: me.custom_field_names, hidesEmpty: hidesEmpty,
                                   hiddenTabs: me.hidden_contact_tabs ?? [],
                                   selfContact: me.self_contact_id.map { ContactID(rawValue: $0) })
    }

    /// `GET /users/birthday-circle-filter`, because `/users/me` does not hold it. Only Meerkat 2.0 has it.
    func birthdayFilter() async throws(MeerkatError) -> BirthdayFilter {
        let wire = try await get("users/birthday-circle-filter", query: [], as: WireCircleFilter.self)
        return BirthdayFilter(meerkatMode: wire.mode, circles: wire.circles)
    }

    private func contacts() async throws(MeerkatError) -> [WireContact] {
        try await allPages("contacts", query: [
            URLQueryItem(name: "sort", value: "id"),
            URLQueryItem(name: "order", value: "asc"),
            URLQueryItem(name: "include_archived", value: "true"),
            URLQueryItem(name: "includes", value: "relationships,employment_history,notes,reminders"),
            URLQueryItem(name: "fields", value: Self.contactFields),
        ], as: WireContactPage.self)
    }

    /// Every activity, those with no participants too, which no contact's list holds (#157).
    /// Without `include=contacts` Meerkat sends no participants.
    func activities() async throws(MeerkatError) -> [Activity] {
        try await allPages("activities", query: [URLQueryItem(name: "include", value: "contacts")],
                           as: WireActivityPage.self).map(Activity.init(wire:))
    }

    /// `GET /notes` lists only the notes that belong to no contact.
    func journal() async throws(MeerkatError) -> Journal {
        Journal(try await allPages("notes", query: [], as: WireNotePage.self).map(Note.init(wire:)))
    }

    /// `GET /export`, for the life events and the gifts: no list of contacts holds them, and each
    /// contact's own lists would cost two requests for each contact (ADR-0025). Only Meerkat 2.0 has
    /// their sections.
    private func export() async throws(MeerkatError) -> ExportFile {
        let (data, status) = try await send("export", query: [], accept: "text/csv")
        guard let export = ExportFile(data) else { throw .notMeerkat(httpStatus: status) }
        return export
    }

    private static func lifeEvents(in export: ExportFile) throws(MeerkatError) -> [ContactID: ContactLifeEvents] {
        let section = "LIFE EVENTS"
        var events: [ContactID: [LifeEvent]] = [:]
        for row in try export.rows(of: section, columns: ["ID", "Contact ID", "Type", "Date", "Note"]) {
            guard let id = UInt(row[0]) else { throw .unexpectedResponse(context: "export.\(section).ID") }
            guard let contact = UInt(row[1]) else { throw .unexpectedResponse(context: "export.\(section).Contact ID") }
            events[ContactID(rawValue: contact), default: []]
                .append(LifeEvent(id: id, type: row[2], date: PartialDate(meerkat: row[3]), note: row[4]))
        }
        return events.mapValues(ContactLifeEvents.init)
    }

    private static func gifts(in export: ExportFile) throws(MeerkatError) -> [Gift] {
        let section = "GIFTS"
        var gifts: [Gift] = []
        for row in try export.rows(of: section, columns: ["ID", "Title", "Description", "URL", "Status", "Date", "Contact IDs"]) {
            guard let id = UInt(row[0]) else { throw .unexpectedResponse(context: "export.\(section).ID") }
            let ids = row[6].components(separatedBy: "; ")
            let contacts = ids.compactMap { UInt($0).map(ContactID.init(rawValue:)) }
            guard contacts.count == ids.count else { throw .unexpectedResponse(context: "export.\(section).Contact IDs") }
            gifts.append(Gift(id: id, title: row[1], description: row[2], url: row[3], status: GiftStatus(meerkat: row[4]),
                              date: PeriodDate(meerkat: row[5]), contacts: Set(contacts)))
        }
        return gifts
    }

    /// `GET /contacts/:id/reminder-completions`, newest first and not paged. 404 is `.notFound`.
    /// Not part of `snapshot()`: only this per-contact endpoint sends completions (ADR-0020).
    func reminderCompletions(of id: ContactID) async throws(MeerkatError) -> [ReminderCompletion] {
        try await get("contacts/\(id.rawValue)/reminder-completions", query: [], as: WireCompletionList.self)
            .completions.map(ReminderCompletion.init(wire:)).newestFirst()
    }

    /// `GET /trash/contacts`, newest deletion first and not paged. Only Meerkat 2.0 has it.
    func trash() async throws(MeerkatError) -> Trash {
        Trash(wire: try await get("trash/contacts", query: [], as: WireTrash.self))
    }

    private func allPages<Page: WirePage>(_ path: String, query: [URLQueryItem], as _: Page.Type)
        async throws(MeerkatError) -> [Page.Item] {
        var items: [Page.Item] = []
        var page = 1
        while true {
            let result = try await get(path, query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "limit", value: String(Self.pageSize)),
            ] + query, as: Page.self)
            let batch = result.items ?? []
            items += batch
            guard !batch.isEmpty, items.count < result.total else { break }
            page += 1
        }
        return items
    }

    private static let pageSize = 100
    /// Each release leaves out the names it doesn't know.
    private static let contactFields = [
        "ID", "firstname", "lastname", "nickname", "birthday", "archived", "photo", "photo_thumbnail",
        "emails", "phones", "addresses", "urls", "impps", "prefix", "middle_name", "suffix",
        "organization", "department", "job_title", "role", "work_information", "gender", "pronouns", "anniversary",
        "is_deceased", "deceased_date", "how_we_met", "food_preference", "contact_information", "note",
        "custom_fields", "circles",
    ].joined(separator: ",")

    /// The server's current picture of the key's contact or item, whatever the key's ref: Meerkat
    /// serves no picture by name. 404 is `.notFound`.
    func photo(_ key: PhotoKey) async throws(MeerkatError) -> PhotoJPEG {
        let path = switch key {
        case .contact(let id, _): "contacts/\(id.rawValue)/profile_picture"
        case .item(let item, _): item.imagePath
        }
        let (data, _) = try await send(path, query: [], accept: "image/jpeg")
        guard let jpeg = PhotoJPEG(data) else { throw .unexpectedResponse(context: path) }
        return jpeg
    }

    /// `GET /contacts/:id/profile_picture?thumbnail=true&v=`, built from the ref, never from the
    /// path the server sent, so the token goes only to the signed-in server.
    func thumbnail(_ ref: ThumbnailRef) async throws(MeerkatError) -> PhotoJPEG {
        let (data, _) = try await send("contacts/\(ref.contact.rawValue)/profile_picture", query: [
            URLQueryItem(name: "thumbnail", value: "true"), URLQueryItem(name: "v", value: ref.version),
        ], accept: "image/jpeg")
        guard let jpeg = PhotoJPEG(data) else { throw .unexpectedResponse(context: "thumbnail") }
        return jpeg
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem], as _: T.Type)
        async throws(MeerkatError) -> T {
        let (data, status) = try await send(path, query: query, accept: "application/json")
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

    static func mintCredentials(server: ServerURL, login: PasswordLogin, tokenName: String,
                                stubProtocols: [AnyClass] = []) async throws(SignInError) -> Credentials {
        let session = session(stubProtocols: stubProtocols)
        let reply: Data
        let response: HTTPURLResponse
        do throws(Failure) {
            (reply, response) = try await exchange(
                post("login", on: server, body: WireLogin(identifier: login.identifier, password: login.password)),
                on: session)
        } catch {
            throw signInError(error)
        }
        guard (try? JSONDecoder().decode(WireJSONObject.self, from: reply)) != nil else {
            throw .meerkat(.notMeerkat(httpStatus: response.statusCode))
        }
        guard let jwt = sessionJWT(in: response) else { throw .noSessionCookie }

        var mint = post("api-tokens", on: server, body: WireNewToken(name: tokenName))
        mint.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        let data: Data
        do throws(Failure) {
            (data, _) = try await exchange(mint, on: session)
        } catch {
            throw .mintFailed(meerkatError(error))
        }
        guard let credentials = mintedCredentials(data, on: server) else {
            throw .mintFailed(.unexpectedResponse(context: "api-tokens"))
        }
        return credentials
    }

    private static func mintedCredentials(_ reply: Data, on server: ServerURL) -> Credentials? {
        guard let created = try? JSONDecoder().decode(WireCreatedToken.self, from: reply),
              let token = APIToken(userInput: created.token)
        else { return nil }
        return Credentials(server: server, token: token,
                           origin: .minted(MintedToken(id: created.id, name: created.name)))
    }

    /// `POST /device-auth`. Meerkat 1.8.0 answers it with a plain-text 404.
    static func startDeviceSignIn(server: ServerURL, tokenName: String, stubProtocols: [AnyClass] = [])
        async throws(DeviceSignInError) -> DeviceAuthorization {
        let reply: Data
        let response: HTTPURLResponse
        do throws(Failure) {
            (reply, response) = try await exchange(post("device-auth", on: server, body: WireNewToken(name: tokenName)),
                                                   on: session(stubProtocols: stubProtocols))
        } catch .http(status: 404, envelope: nil) {
            throw .unsupported
        } catch {
            throw .meerkat(meerkatError(error))
        }
        guard (try? JSONDecoder().decode(WireJSONObject.self, from: reply)) != nil else {
            throw .meerkat(.notMeerkat(httpStatus: response.statusCode))
        }
        guard let wire = try? JSONDecoder().decode(WireDeviceAuthorization.self, from: reply),
              let authorization = DeviceAuthorization(server: server, wire: wire, now: .now)
        else { throw .meerkat(.unexpectedResponse(context: "device-auth")) }
        return authorization
    }

    /// `POST /device-auth/token`, once. The poll after the approval makes the token, and only its reply
    /// holds it: never cancel a poll, or a token that no one holds can stay on the server.
    static func pollDeviceSignIn(_ authorization: DeviceAuthorization, stubProtocols: [AnyClass] = [])
        async throws(DeviceSignInError) -> DeviceSignInPoll {
        let reply: Data
        do throws(Failure) {
            (reply, _) = try await exchange(
                post("device-auth/token", on: authorization.server,
                     body: WireDevicePoll(device_code: authorization.deviceCode)),
                on: session(stubProtocols: stubProtocols))
        } catch {
            guard case .http(let status, let envelope) = error else { throw .meerkat(meerkatError(error)) }
            switch (status, envelope?.error.code) {
            case (_, "authorization_pending"): return .pending
            case (_, "slow_down"), (429, _): return .slowDown
            case (_, "access_denied"): throw .denied
            case (_, "expired_token"): throw .expired
            default: throw .meerkat(meerkatError(error))
            }
        }
        guard let credentials = mintedCredentials(reply, on: authorization.server) else {
            throw .meerkat(.unexpectedResponse(context: "device-auth.token"))
        }
        return .approved(credentials)
    }

    func revokeOwnToken() async throws(MeerkatError) {
        guard case .minted(let minted) = credentials.origin else { return }
        do throws(MeerkatError) {
            _ = try await send("api-tokens/\(minted.id)", method: "DELETE", query: [], accept: "application/json")
        } catch .tokenRejected, .notFound {
            return
        }
    }

    /// `POST /users/change-password`. Meerkat revokes no API token, so these credentials stay good.
    ///
    /// Try Again after any failure is a plain resend. If an earlier attempt landed and its reply was
    /// lost, the resend's current password is now wrong. So after that refusal this asks once more,
    /// with the new password as both. Meerkat checks the current password first, so a refusal of
    /// `new_password` proves that the account already has it. Neither refusal counts toward the
    /// sign-in lock.
    func changePassword(_ change: PasswordChange) async throws(PasswordChangeError) {
        do throws(Failure) {
            return try await sendPassword(change.new, current: change.current)
        } catch {
            guard Self.refusedField(error) == "current_password" else {
                throw .failed(Self.passwordSendFailure(error))
            }
        }
        do throws(Failure) {
            try await sendPassword(change.new, current: change.new)
        } catch {
            switch Self.refusedField(error) {
            case "new_password": return
            case "current_password": throw .wrongCurrent
            default: throw .failed(.outcomeUnknown(Self.meerkatError(error)))
            }
        }
    }

    private func sendPassword(_ new: String, current: String) async throws(Failure) {
        var request = Self.post("users/change-password", on: credentials.server,
                                body: WirePasswordChange(current_password: current, new_password: new))
        request.setValue("Bearer \(credentials.token.secret)", forHTTPHeaderField: "Authorization")
        let (reply, response) = try await Self.exchange(request, on: session)
        guard (try? JSONDecoder().decode(WireJSONObject.self, from: reply)) != nil else {
            throw .http(status: response.statusCode, envelope: nil)
        }
    }

    /// The field an `INVALID_INPUT` refusal names.
    private static func refusedField(_ failure: Failure) -> String? {
        guard case .http(_, let envelope?) = failure, envelope.error.code == "INVALID_INPUT",
              case .string(let field)? = envelope.error.details?["field"]
        else { return nil }
        return field
    }

    /// Meerkat's reasons start with its own field name, "NewPassword is too weak. …" in 1.8.0 and
    /// "new_password …" after it, or with "password".
    private static func passwordSendFailure(_ failure: Failure) -> SendFailure {
        guard case .http(_, let envelope?) = failure, envelope.error.code == "VALIDATION_ERROR" else {
            return SendFailure(meerkatError(failure))
        }
        let names = ["NewPassword", "new_password", "password"]
        let reasons = names.compactMap { name -> String? in
            if case .string(let reason)? = envelope.error.details?[name] { reason } else { nil }
        }
        var reason = reasons.first ?? envelope.error.message
        if !reason.hasSuffix(".") { reason += "." }
        guard let name = names.first(where: reason.hasPrefix) else { return .rejected(message: reason) }
        return .rejected(message: "The new password" + reason.dropFirst(name.count))
    }

    private static func post(_ path: String, on server: ServerURL, body: some Encodable) -> URLRequest {
        var request = URLRequest(url: server.url.appending(path: "api/v1/\(path)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONEncoder().encode(body)
        return request
    }

    private static func sessionJWT(in response: HTTPURLResponse) -> String? {
        guard let url = response.url, let header = response.value(forHTTPHeaderField: "Set-Cookie") else { return nil }
        return HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url)
            .first { $0.name == "auth_token" && !$0.value.isEmpty }?.value
    }

    private static func signInError(_ failure: Failure) -> SignInError {
        guard case .http(let status, let envelope?) = failure else { return .meerkat(meerkatError(failure)) }
        switch (status, envelope.error.code) {
        case (401, "INVALID_CREDENTIALS"):
            return .wrongPassword
        case (429, "RATE_LIMIT_EXCEEDED"):
            // Without details it is the per-address request limit, not a locked account.
            let details = envelope.error.details
            if case .string(let at)? = details?["retry_after_at"], let until = WireTime.parse(at) {
                return .lockedOut(until: until)
            }
            if case .integer(let seconds)? = details?["retry_after"] {
                return .lockedOut(until: .now.addingTimeInterval(TimeInterval(seconds)))
            }
            return .meerkat(.rateLimited)
        default:
            return .meerkat(meerkatError(failure))
        }
    }

    /// A 2xx body and its status; anything else as a `MeerkatError`. Internal so
    /// `MeerkatWrites.swift` can reach it; a body can only be a `WriteBody`, which only that file
    /// can make.
    func send(_ path: String, method: String = "GET", query: [URLQueryItem], accept: String,
              body: WriteBody? = nil) async throws(MeerkatError) -> (Data, status: Int) {
        var url = credentials.server.url.appending(path: "api/v1/\(path)")
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(credentials.token.secret)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body.data
        }
        do throws(Failure) {
            let (data, response) = try await Self.exchange(request, on: session)
            return (data, response.statusCode)
        } catch {
            throw Self.meerkatError(error)
        }
    }

    private enum Failure: Error {
        case transport(URLError.Code)
        case http(status: Int, envelope: WireErrorEnvelope?)
    }

    private static func exchange(_ request: URLRequest, on session: URLSession)
        async throws(Failure) -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw .transport(error.code)
        } catch {
            throw .transport(.unknown)
        }
        let http = response as? HTTPURLResponse
        guard let http, (200..<300).contains(http.statusCode) else {
            throw .http(status: http?.statusCode ?? 0,
                        envelope: try? JSONDecoder().decode(WireErrorEnvelope.self, from: data))
        }
        return (data, http)
    }

    private static func meerkatError(_ failure: Failure) -> MeerkatError {
        switch failure {
        case .transport(let code):
            return .unreachable(code)
        case .http(let status, nil):
            return .notMeerkat(httpStatus: status)
        case .http(_, let envelope?):
            switch envelope.error.code {
            case "UNAUTHORIZED", "TOKEN_INVALID", "TOKEN_EXPIRED": return .tokenRejected
            case "NOT_FOUND": return .notFound
            case "RATE_LIMIT_EXCEEDED": return .rateLimited
            default: return .server(code: envelope.error.code, message: envelope.message)
            }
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

private protocol WirePage: Decodable {
    associatedtype Item: Decodable
    var items: [Item]? { get }
    var total: Int { get }
}

private struct WireContactPage: WirePage {
    let contacts: [WireContact]?
    let total: Int
    var items: [WireContact]? { contacts }
}

private struct WireNotePage: WirePage {
    let notes: [WireNote]?
    let total: Int
    var items: [WireNote]? { notes }
}

private struct WireActivityPage: WirePage {
    let activities: [WireActivity]?
    let total: Int
    var items: [WireActivity]? { activities }
}

private struct WireContact: Decodable {
    let ID: UInt
    let firstname: String
    let lastname: String
    let nickname: String
    let birthday: String
    let archived: Bool
    let photo: String?
    let photo_thumbnail: String?
    let emails: [WireValue]?
    let phones: [WireValue]?
    let addresses: [WireAddress]?
    let urls: [WireValue]?
    let impps: [WireValue]?
    let prefix: String
    let middle_name: String
    let suffix: String
    let organization: String
    let department: String
    let job_title: String
    let role: String
    let work_information: String
    let gender: String
    /// Absent before Meerkat 2.0, as `note` is.
    let pronouns: String?
    /// Absent from Meerkat 2.0.
    let anniversary: String?
    let is_deceased: Bool
    let deceased_date: String
    let how_we_met: String
    let food_preference: String
    let contact_information: String
    let note: String?
    let custom_fields: [String: String]?
    let circles: [String]?
    let relationships: [WireRelationship]?
    let employment_histories: [WireJob]?
    let notes: [WireNote]?
    let reminders: [WireReminder]?
}

private struct WireValue: Decodable {
    let type: String
    let value: String
}

private struct WireAddress: Decodable {
    let type: String
    let street: String
    let city: String
    let region: String
    let postal: String
    let country: String
}

private struct WireRelationship: Decodable {
    let ID: UInt
    let name: String
    let type: String
    let gender: String
    let birthday: String
    /// Absent before Meerkat 2.0, as `end_date` is.
    let start_date: String?
    let end_date: String?
    let contact_id: UInt
    let related_contact_id: UInt?
}

private struct WireJob: Decodable {
    let ID: UInt
    let organization: String
    let department: String
    let job_title: String
    let role: String
    let start_date: String
    let end_date: String
    let notes: String
}

private struct WireNote: Decodable {
    let ID: UInt
    let content: String
    let date: WireTime
    /// Absent before Meerkat 2.0, and "" for none.
    let image: String?
}

/// `recurrence` is any string here: Meerkat validates it, and `Recurrence` keeps one it doesn't know.
private struct WireReminder: Decodable {
    let ID: UInt
    let message: String
    let remind_at: WireTime
    let recurrence: String
    let by_mail: Bool?
    let reoccur_from_completion: Bool?
}

private struct WireCompletionList: Decodable {
    let completions: [WireCompletion]
}

private struct WireCompletion: Decodable {
    let ID: UInt
    let message: String
    let completed_at: WireTime
}

private struct WireTrash: Decodable {
    let contacts: [WireTrashedContact]
    let retention_days: Int
}

private struct WireTrashedContact: Decodable {
    let ID: UInt
    let firstname: String
    let lastname: String
    let nickname: String
    let deleted_at: WireTime
    /// Null when the server never empties the trash by itself.
    let purge_at: WireTime?
}

private struct WireActivity: Decodable {
    let ID: UInt
    let title: String
    let description: String
    let location: String
    let date: WireTime
    /// Absent before Meerkat 2.0, and null for an activity of one day.
    let end_date: WireTime?
    /// The participants; `omitempty` drops an empty list.
    let contacts: [WireParticipant]?
    /// Absent before Meerkat 2.0, and "" for none.
    let image: String?
}

private struct WireParticipant: Decodable {
    let ID: UInt
}

/// Go's `time.Time` in JSON: RFC 3339, with fractional seconds only when they aren't zero. Go
/// always writes a valid time, so anything else is a malformed response.
struct WireTime: Decodable {
    let date: Date

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let date = Self.parse(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an RFC 3339 time")
        }
        self.date = date
    }

    static func parse(_ raw: String) -> Date? {
        (try? fractional.parse(raw)) ?? (try? whole.parse(raw))
    }

    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let whole = Date.ISO8601FormatStyle()
}

private struct WireMe: Decodable {
    /// Required: a JSON reply with no username is not Meerkat's `/users/me`.
    let username: String
    let custom_field_names: [String]?
    let enabled_contact_fields: [String]?
    /// Absent before Meerkat 1.8.0.
    let hide_empty_contact_fields: Bool?
    /// Absent before Meerkat 2.0.
    let hidden_contact_tabs: [String]?
    /// Absent before Meerkat 2.0, and null when no contact is marked.
    let self_contact_id: UInt?
}

private struct WireCircleFilter: Decodable {
    let mode: String
    let circles: [String]
}

private struct WireErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String
        let details: JSONObject?
    }
    let error: Body

    /// What to tell the user. A `VALIDATION_ERROR` names each failing field in `details`, with a
    /// readable reason ("Value must be a valid email address"); those replace Meerkat's generic
    /// "Request validation failed" (#107). Sorted by field, so the text is stable.
    var message: String {
        guard error.code == "VALIDATION_ERROR", let details = error.details else { return error.message }
        let reasons = details.sorted { $0.key < $1.key }.compactMap { _, value -> String? in
            if case .string(let reason) = value, !reason.isEmpty { reason + "." } else { nil }
        }
        return reasons.isEmpty ? error.message : reasons.joined(separator: " ")
    }
}

private struct WireLogin: Encodable {
    let identifier: String
    let password: String
}

private struct WirePasswordChange: Encodable {
    let current_password: String
    let new_password: String
}

private struct WireJSONObject: Decodable {}

private struct WireNewToken: Encodable {
    let name: String
}

private struct WireDeviceAuthorization: Decodable {
    let device_code: String
    let user_code: String
    let verification_uri: String
    let verification_uri_complete: String
    let expires_in: Int
    let interval: Int
}

private struct WireDevicePoll: Encodable {
    let device_code: String
}

private struct WireCreatedToken: Decodable {
    let id: UInt
    let name: String
    let token: String
}

extension Person {
    /// One contact as `GET /contacts/:id`, a list page or a contact write's reply sends it, read
    /// the way the refresh reads it, but with no life events. Nil when it isn't a Meerkat contact.
    init?(record: JSONObject) {
        guard let data = try? JSONEncoder().encode(record),
              let wire = try? JSONDecoder().decode(WireContact.self, from: data)
        else { return nil }
        self.init(wire: wire, lifeEvents: .empty)
    }
}

private extension Person {
    init(wire: WireContact, lifeEvents: ContactLifeEvents) {
        self.init(
            id: ContactID(rawValue: wire.ID),
            firstName: wire.firstname,
            lastName: wire.lastname,
            nickname: wire.nickname,
            birthday: PartialDate(meerkat: wire.birthday),
            isArchived: wire.archived,
            thumbnail: Thumbnail(meerkat: wire.photo_thumbnail ?? "", of: ContactID(rawValue: wire.ID)),
            photo: wire.photo.flatMap(PhotoRef.init(meerkat:)),
            details: ContactDetails(
                emails: (wire.emails ?? []).map(LabeledValue.init(wire:)),
                phones: (wire.phones ?? []).map(LabeledValue.init(wire:)),
                addresses: (wire.addresses ?? []).map {
                    PostalAddress(label: $0.type, street: $0.street, city: $0.city, region: $0.region,
                                  postal: $0.postal, country: $0.country)
                },
                urls: (wire.urls ?? []).map(LabeledValue.init(wire:)),
                impps: (wire.impps ?? []).map(LabeledValue.init(wire:)),
                prefix: wire.prefix,
                middleName: wire.middle_name,
                suffix: wire.suffix,
                organization: wire.organization,
                department: wire.department,
                jobTitle: wire.job_title,
                role: wire.role,
                workInformation: wire.work_information,
                gender: wire.gender,
                pronouns: wire.pronouns ?? "",
                anniversary: wire.anniversary.flatMap(PartialDate.init(meerkat:)),
                isDeceased: wire.is_deceased,
                deceasedDate: PartialDate(meerkat: wire.deceased_date),
                howWeMet: wire.how_we_met,
                foodPreference: wire.food_preference,
                contactInformation: wire.contact_information,
                note: wire.note ?? "",
                customFields: wire.custom_fields ?? [:],
                employment: EmploymentHistory((wire.employment_histories ?? []).map(Job.init(wire:))),
                notes: ContactNotes((wire.notes ?? []).map(Note.init(wire:))),
                reminders: ContactReminders((wire.reminders ?? []).map {
                    Reminder(id: $0.ID, message: $0.message, remindAt: $0.remind_at.date,
                             recurrence: Recurrence(meerkat: $0.recurrence), byMail: $0.by_mail ?? false,
                             reoccursFromCompletion: $0.reoccur_from_completion ?? false)
                }),
                lifeEvents: lifeEvents
            ),
            circles: wire.circles ?? []
        )
    }
}

private extension Thumbnail {
    /// Meerkat 1.8.0 sends a data URL, later releases a path (#118). Anything else, or a thumbnail
    /// of another contact, is no thumbnail: it never fails the refresh.
    init(meerkat raw: String, of contact: ContactID) {
        if raw.hasPrefix("data:") {
            let base64 = raw.split(separator: ",", maxSplits: 1).dropFirst().first
            self = base64.flatMap { Data(base64Encoded: String($0)) }.map(Thumbnail.inline) ?? .none
        } else if let ref = ThumbnailRef(meerkat: raw, of: contact) {
            self = .pending(ref, stale: nil)
        } else {
            self = .none
        }
    }
}

private extension Note {
    init(wire: WireNote) {
        self.init(id: wire.ID, date: wire.date.date, content: wire.content, image: wire.image.flatMap(PhotoRef.init(meerkat:)))
    }
}

private extension ReminderCompletion {
    init(wire: WireCompletion) {
        self.init(id: wire.ID, message: wire.message, completedAt: wire.completed_at.date)
    }
}

private extension Trash {
    init(wire: WireTrash) {
        self.init(contacts: wire.contacts.map {
            TrashedContact(id: ContactID(rawValue: $0.ID), firstName: $0.firstname, lastName: $0.lastname,
                           nickname: $0.nickname, deletedAt: $0.deleted_at.date, purgeAt: $0.purge_at?.date)
        }, retentionDays: wire.retention_days)
    }
}

private extension Activity {
    init(wire: WireActivity) {
        self.init(id: wire.ID, title: wire.title, date: wire.date.date, endDate: wire.end_date?.date,
                  location: wire.location, description: wire.description,
                  participants: Set((wire.contacts ?? []).map { ContactID(rawValue: $0.ID) }),
                  image: wire.image.flatMap(PhotoRef.init(meerkat:)))
    }
}

private extension LabeledValue {
    init(wire: WireValue) { self.init(label: wire.type, value: wire.value) }
}

private extension Job {
    init(wire: WireJob) {
        self.init(id: wire.ID, organization: wire.organization, department: wire.department,
                  jobTitle: wire.job_title, role: wire.role, start: PeriodDate(meerkat: wire.start_date),
                  end: PeriodEnd(meerkat: wire.end_date), notes: wire.notes)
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
            birthday: PartialDate(meerkat: wire.birthday),
            gender: wire.gender,
            period: Period(meerkatStart: wire.start_date ?? "", end: wire.end_date ?? "")
        )
    }
}
