import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat's activity endpoints over an in-memory table, plus `users/me`, an empty journal and
/// one page of contacts, so a refresh works too. As Meerkat's handlers do: a record carries its
/// participants as `contacts` (left out when none); the list of all activities does so only with
/// `include=contacts`, newest first, and pages with `page` and `limit` (default 25); a POST answers 404
/// for an unknown participant before it stores anything and replies wrapped; a PUT sets the four
/// fields from the body, replaces the participants only when `contact_ids` is there, moves
/// `UpdatedAt`, and replies with the bare record. Meerkat 2.0 also has `end_date`: a POST or PUT
/// without one clears it, one on the day of `date` is stored as null, and one on an earlier day is a 400. It also
/// has images.
final class ActivityServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: ActivityTable

    /// `contacts` maps each contact id to its first name. Each activity's `participants` key holds
    /// its contact ids; it is not a Meerkat key and is never sent.
    init(activities: [[String: Any]], contacts: [Int: String], release: MeerkatRelease = .v1, middleware: Middleware? = nil) {
        let table = ActivityTable(activities: activities, contacts: contacts, release: release)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    func activity(_ id: UInt) -> JSONObject? { table.record(id) }
    func participants(_ id: UInt) -> Set<Int>? { table.participants(id) }
    /// Changes a stored activity the way another client's write would; `touch: false` leaves
    /// `UpdatedAt`, as deleting a participant contact does.
    func edit(_ id: UInt, touch: Bool = true, _ change: (inout JSONObject, inout Set<Int>) -> Void) {
        table.edit(id, touch: touch, change)
    }
    /// Renames a contact, which changes no activity row.
    func rename(_ contact: Int, to name: String) { table.rename(contact, to: name) }
    func remove(_ id: UInt) { table.remove(id) }

    var writes: [String] {
        requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
    }
}

private final class ActivityTable: Sendable {
    private struct Row {
        var record: JSONObject
        var participants: Set<Int>
    }

    private struct State {
        var rows: [UInt: Row]
        var contacts: [Int: String]
        var nextID: UInt = 100
        var clock = 0
        var images = ItemImages()

        mutating func touch(_ row: inout Row) {
            clock += 1
            row.record["UpdatedAt"] = .string("2026-12-11T10:00:\(String(format: "%02d", clock))Z")
        }

        /// As a GET, PUT or POST reply shows it.
        func render(_ row: Row) -> JSONObject {
            var record = row.record
            if !row.participants.isEmpty {
                record["contacts"] = .array(row.participants.sorted().map { id in
                    .object(jsonObject(Fixture.contact(id, contacts[id] ?? "")))
                })
            }
            return record
        }
    }

    private let state: Mutex<State>
    private let release: MeerkatRelease

    init(activities: [[String: Any]], contacts: [Int: String], release: MeerkatRelease) {
        self.release = release
        var rows: [UInt: Row] = [:]
        for activity in activities {
            var record = jsonObject(activity)
            if release == .v2 { record.merge(["end_date": .null, "image": .string("")]) { old, _ in old } }
            var participants: Set<Int> = []
            if case .array(let ids)? = record.removeValue(forKey: "participants") {
                for case .integer(let id) in ids { participants.insert(Int(id)) }
            }
            if case .integer(let id)? = record["ID"] { rows[UInt(id)] = Row(record: record, participants: participants) }
        }
        state = Mutex(State(rows: rows, contacts: contacts))
    }

    func record(_ id: UInt) -> JSONObject? { state.withLock { state in state.rows[id].map { state.render($0) } } }
    func participants(_ id: UInt) -> Set<Int>? { state.withLock { $0.rows[id]?.participants } }

    func edit(_ id: UInt, touch: Bool, _ change: (inout JSONObject, inout Set<Int>) -> Void) {
        state.withLock { state in
            guard var row = state.rows[id] else { return }
            change(&row.record, &row.participants)
            if touch { state.touch(&row) }
            state.rows[id] = row
        }
    }

    func rename(_ contact: Int, to name: String) { state.withLock { $0.contacts[contact] = name } }
    func remove(_ id: UInt) { state.withLock { _ = $0.rows.removeValue(forKey: id) } }

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: Fixture.user(release)) }
        if route == "GET users/birthday-circle-filter", release == .v2 { return .init(status: 200, body: Fixture.birthdayFilter()) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        if route == "GET export", release == .v2 { return .csv(Fixture.export()) }
        return state.withLock { state in
            if route == "GET contacts" {
                let page = state.contacts.keys.sorted().map { id in
                    Fixture.contact(id, state.contacts[id] ?? "")
                }
                return .init(status: 200, body: Fixture.page(page, total: page.count))
            }
            if route == "GET activities" {
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
                let (page, limit) = (Int(value("page") ?? "") ?? 1, Int(value("limit") ?? "") ?? 25)
                let withContacts = value("include") == "contacts"
                let newestFirst = state.rows.sorted { a, b in
                    let (x, y) = (Self.date(of: a.value), Self.date(of: b.value))
                    return x != y ? x > y : a.key > b.key
                }.map(\.value)
                let items = newestFirst.dropFirst((page - 1) * limit).prefix(limit)
                    .map { JSONValue.object(withContacts ? state.render($0) : $0.record) }
                return .init(status: 200, body: encode([
                    "activities": .array(items), "total": .integer(Int64(newestFirst.count)),
                    "page": .integer(Int64(page)), "limit": .integer(Int64(limit)),
                ]))
            }
            if let match = route.wholeMatch(of: /GET contacts\/(\d+)\/activities/) {
                let contact = Int(match.1) ?? 0
                guard state.contacts[contact] != nil else { return .init(status: 404, body: Fixture.error("NOT_FOUND")) }
                let own = state.rows.values.filter { $0.participants.contains(contact) }.map { state.render($0) }
                return .init(status: 200, body: encode(["activities": .array(own.map(JSONValue.object))]))
            }
            if route == "POST activities" {
                let body = ActivityServer.body(request)
                if let refusal = refusal(body) { return refusal }
                guard let ids = Self.ids(body["contact_ids"]), ids.allSatisfy({ state.contacts[$0] != nil }) else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "One or more contacts not found"))
                }
                state.nextID += 1
                var row = Row(record: jsonObject(Fixture.activity(Int(state.nextID), title: "", date: "")),
                              participants: Set(ids))
                setFields(&row.record, from: body)
                if release == .v2 { row.record["image"] = .string("") }
                state.rows[state.nextID] = row
                return .init(status: 200, body: encode(["message": .string("Activity created successfully"),
                                                        "activity": .object(state.render(row))]))
            }
            if release == .v2, let match = route.wholeMatch(of: /(GET|POST|DELETE) activities\/(\d+)\/image/),
               let id = UInt(match.2), var row = state.rows[id] {
                let (reply, changed) = state.images.respond(to: request, for: &row.record)
                if changed { state.touch(&row) }
                state.rows[id] = row
                return reply
            }
            guard let match = route.wholeMatch(of: /(GET|PUT|DELETE) activities\/(\d+)/),
                  var row = state.rows[UInt(match.2) ?? 0]
            else { return .init(status: 404, body: Fixture.error("NOT_FOUND")) }
            let id = UInt(match.2) ?? 0
            switch method {
            case "GET":
                return .init(status: 200, body: encode(state.render(row)))
            case "PUT":
                let body = ActivityServer.body(request)
                if let refusal = refusal(body) { return refusal }
                if let value = body["contact_ids"], value != .null {
                    guard let ids = Self.ids(value), ids.allSatisfy({ state.contacts[$0] != nil }) else {
                        return .init(status: 404, body: Fixture.error("NOT_FOUND", "One or more contacts not found"))
                    }
                    row.participants = Set(ids)
                }
                setFields(&row.record, from: body)
                state.touch(&row)
                state.rows[id] = row
                return .init(status: 200, body: encode(state.render(row)))
            default:
                state.rows[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Activity deleted"]))
            }
        }
    }

    private static func date(of row: Row) -> String {
        if case .string(let date)? = row.record["date"] { date } else { "" }
    }

    /// The UTC day of a time in `body`.
    private static func day(_ key: String, of body: JSONObject) -> String? {
        if case .string(let time)? = body[key] { String(time.prefix(10)) } else { nil }
    }

    private func refusal(_ body: JSONObject) -> StubServer.Reply? {
        guard release == .v2, let first = Self.day("date", of: body), let last = Self.day("end_date", of: body), last < first
        else { return nil }
        return .init(status: 400, body: Fixture.error("INVALID_INPUT", "must not be before date"))
    }

    private func setFields(_ record: inout JSONObject, from body: JSONObject) {
        if release == .v2 {
            let last = Self.day("end_date", of: body)
            record["end_date"] = last == Self.day("date", of: body) ? .null : last.map { .string($0 + "T00:00:00Z") } ?? .null
        }
        for key in ["title", "description", "location"] { record[key] = body[key] ?? .string("") }
        record["date"] = body["date"] ?? .string("0001-01-01T00:00:00Z")
    }

    private static func ids(_ value: JSONValue?) -> [Int]? {
        switch value ?? .null {
        case .null: return []
        case .array(let items):
            var ids: [Int] = []
            for item in items {
                guard case .integer(let id) = item else { return nil }
                ids.append(Int(id))
            }
            return ids
        default: return nil
        }
    }
}

extension ActivityServer {
    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}
