import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat 1.8.0's note endpoints over an in-memory table, plus `users/me` and one page of
/// contacts that carry their notes, so a refresh works too. As 1.8.0's handlers do, a PUT sets
/// `content`, `date` and `contact_id` from the body (no `contact_id` detaches the note), a POST adds
/// a note, a DELETE removes it, and every write moves `UpdatedAt`. `middleware` sees each request
/// first and can answer it itself, fail it, or pass it on to `meerkat`. Meerkat 2.0 also has images.
final class NoteServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: NoteTable

    init(notes: [[String: Any]], contacts: [Int] = [], release: MeerkatRelease = .v1, middleware: Middleware? = nil) {
        let table = NoteTable(notes: notes, contacts: contacts, release: release)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    func note(_ id: UInt) -> JSONObject? { table.note(id) }
    /// The bytes of each stored image, by its name.
    var images: [String: Data] { table.images }
    /// Changes a stored note the way another client's write would; `touch: false` leaves
    /// `UpdatedAt`, as a change to the expanded contact does.
    func edit(_ id: UInt, touch: Bool = true, _ change: (inout JSONObject) -> Void) { table.edit(id, touch: touch, change) }
    func respond(_ request: URLRequest) throws -> StubServer.Reply { try table.respond(request) }

    static func body(_ request: URLRequest) -> JSONObject {
        request.httpBody.flatMap { try? JSONDecoder().decode(JSONObject.self, from: $0) } ?? [:]
    }
}

private final class NoteTable: Sendable {
    private struct State {
        var notes: [UInt: JSONObject]
        var nextID: UInt = 100
        var clock = 0
        var images = ItemImages()
    }

    private let state: Mutex<State>
    private let contacts: [Int]
    private let release: MeerkatRelease

    init(notes: [[String: Any]], contacts: [Int], release: MeerkatRelease) {
        self.release = release
        let rows = notes.map { release == .v2 ? jsonObject($0).merging(["image": .string("")]) { old, _ in old } : jsonObject($0) }
        state = Mutex(State(notes: Dictionary(uniqueKeysWithValues: rows.map { (Self.id(of: $0), $0) })))
        self.contacts = contacts
    }

    func note(_ id: UInt) -> JSONObject? { state.withLock { $0.notes[id] } }
    var images: [String: Data] { state.withLock { $0.images.files } }

    func edit(_ id: UInt, touch: Bool, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var note = state.notes[id] else { return }
            change(&note)
            if touch {
                state.clock += 1
                note["UpdatedAt"] = .string("2026-12-09T09:00:\(String(format: "%02d", state.clock))Z")
            }
            state.notes[id] = note
        }
    }

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: Fixture.user(release)) }
        if route == "GET users/birthday-circle-filter", release == .v2 { return .init(status: 200, body: Fixture.birthdayFilter()) }
        if route == "GET export", release == .v2 { return .csv(Fixture.export()) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        let all = Array(state.withLock { $0.notes.values })
        if route == "GET contacts" {
            let page = contacts.map { id in
                Fixture.contact(id, "C\(id)", details: ["notes": all.filter { Self.owner(of: $0) == UInt(id) }.map(plain)])
            }
            return .init(status: 200, body: Fixture.page(page, total: page.count))
        }
        if route == "GET notes" {
            let journal = all.filter { Self.owner(of: $0) == nil }.sorted { Self.id(of: $0) > Self.id(of: $1) }
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let page = Int(query.first { $0.name == "page" }?.value ?? "1") ?? 1
            let limit = Int(query.first { $0.name == "limit" }?.value ?? "25") ?? 25
            let slice = Array(journal.dropFirst((page - 1) * limit).prefix(limit))
            return .init(status: 200, body: Fixture.journal(slice.map(plain), total: journal.count, page: page))
        }
        if let match = route.wholeMatch(of: /GET contacts\/(\d+)\/notes/) {
            let notes = all.filter { Self.owner(of: $0) == UInt(match.1) }
            return .init(status: 200, body: Fixture.json(["notes": notes.map(plain)]))
        }
        if route == "POST notes" { return create(request, owner: nil) }
        if let match = route.wholeMatch(of: /POST contacts\/(\d+)\/notes/) { return create(request, owner: UInt(match.1)) }
        if release == .v2, let match = route.wholeMatch(of: /(GET|POST|DELETE) notes\/(\d+)\/image/) {
            let id = UInt(match.2) ?? 0
            return state.withLock { state in
                guard var note = state.notes[id] else { return .init(status: 404, body: Fixture.error("NOT_FOUND")) }
                let (reply, changed) = state.images.respond(to: request, for: &note)
                if changed {
                    state.clock += 1
                    note["UpdatedAt"] = .string("2026-12-09T11:00:\(String(format: "%02d", state.clock))Z")
                }
                state.notes[id] = note
                return reply
            }
        }
        guard let match = route.wholeMatch(of: /(GET|PUT|DELETE) notes\/(\d+)/) else {
            return .init(status: 404, body: Fixture.error("NOT_FOUND"))
        }
        let id = UInt(match.2) ?? 0
        return state.withLock { state in
            guard var note = state.notes[id] else { return .init(status: 404, body: Fixture.error("NOT_FOUND")) }
            switch method {
            case "GET":
                return .init(status: 200, body: encode(note))
            case "PUT":
                let body = NoteServer.body(request)
                note["content"] = body["content"] ?? .string("")
                note["date"] = body["date"] ?? .string("0001-01-01T00:00:00Z")
                note["contact_id"] = body["contact_id"] ?? .null
                state.clock += 1
                note["UpdatedAt"] = .string("2026-12-09T10:00:\(String(format: "%02d", state.clock))Z")
                state.notes[id] = note
                return .init(status: 200, body: encode(["message": .string("Note updated"), "note": .object(note)]))
            default:
                state.notes[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Note deleted"]))
            }
        }
    }

    private func create(_ request: URLRequest, owner: UInt?) -> StubServer.Reply {
        let body = NoteServer.body(request)
        let note = state.withLock { state in
            state.nextID += 1
            var note = jsonObject(Fixture.note(Int(state.nextID), owner: owner.map { Int($0) }, date: "", content: ""))
            note["content"] = body["content"] ?? .string("")
            note["date"] = body["date"] ?? .string("0001-01-01T00:00:00Z")
            if release == .v2 { note["image"] = .string("") }
            state.notes[state.nextID] = note
            return note
        }
        return .init(status: 200, body: encode(["message": .string("Note created"), "note": .object(note)]))
    }
    private static func id(of note: JSONObject) -> UInt {
        if case .integer(let id)? = note["ID"] { UInt(id) } else { 0 }
    }

    private static func owner(of note: JSONObject) -> UInt? {
        if case .integer(let id)? = note["contact_id"] { UInt(id) } else { nil }
    }
}

func jsonObject(_ object: [String: Any]) -> JSONObject {
    try! JSONDecoder().decode(JSONObject.self, from: Fixture.json(object))
}

func encode(_ object: JSONObject) -> Data {
    try! JSONEncoder().encode(object)
}

private func plain(_ object: JSONObject) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: encode(object)) as! [String: Any]
}
