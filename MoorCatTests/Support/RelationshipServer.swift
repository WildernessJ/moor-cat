import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat's relationship endpoints over an in-memory table, plus `users/me`, an empty journal
/// and one page of contacts that carry their rows, so a refresh works too. As Meerkat's handlers do:
/// the owner's list is the only GET and carries `related_contact` for a linked row; a POST or PUT
/// answers 404 for an unknown related contact before it stores anything; a POST replies wrapped and
/// a PUT bare, neither with `related_contact`; `POST contacts` keeps only the first name; a PUT finds
/// the row by its id alone, sets the input fields from the body and moves `UpdatedAt`; a blank name or
/// type is a 400. Meerkat 2.0 also has `start_date` and `end_date`, stored here as sent, unchecked.
final class RelationshipServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: RelationshipTable

    /// `contacts` maps each contact id to its first name.
    init(rows: [[String: Any]], contacts: [Int: String], release: MeerkatRelease = .v1, middleware: Middleware? = nil) {
        let table = RelationshipTable(rows: rows, contacts: contacts, release: release)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    /// As stored, without `related_contact`.
    func row(_ id: UInt) -> JSONObject? { table.row(id) }
    /// Changes a stored row the way another client's write would; `touch: false` leaves `UpdatedAt`.
    func edit(_ id: UInt, touch: Bool = true, _ change: (inout JSONObject) -> Void) { table.edit(id, touch: touch, change) }
    /// Renames a contact, which changes no relationship row.
    func rename(_ contact: Int, to name: String) { table.rename(contact, to: name) }
    func remove(_ id: UInt) { table.remove(id) }

    var writes: [String] {
        requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
    }
}

private final class RelationshipTable: Sendable {
    private struct State {
        var rows: [UInt: JSONObject]
        var contacts: [Int: String]
        var nextID: UInt = 100
        var clock = 0

        mutating func touch(_ row: inout JSONObject) {
            clock += 1
            row["UpdatedAt"] = .string("2026-12-12T10:00:\(String(format: "%02d", clock))Z")
        }

        /// As the owner's list shows it.
        func render(_ row: JSONObject) -> JSONObject {
            var row = row
            if case .integer(let linked)? = row["related_contact_id"] {
                row["related_contact"] = .object(jsonObject(Fixture.contact(Int(linked), contacts[Int(linked)] ?? "",
                                                                             relationships: nil)))
            }
            return row
        }

        func owned(by contact: Int) -> [JSONObject] {
            rows.keys.sorted().compactMap { rows[$0] }.filter { $0["contact_id"] == .integer(Int64(contact)) }
        }

        /// Nil when the body is fine; otherwise Meerkat's reply.
        func refusal(_ body: JSONObject) -> StubServer.Reply? {
            for key in ["name", "type"] {
                guard case .string(let value)? = body[key], !value.isEmpty else {
                    return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "\(key) is required"))
                }
            }
            if case .integer(let linked)? = body["related_contact_id"], contacts[Int(linked)] == nil {
                return .init(status: 404, body: Fixture.error("NOT_FOUND", "Related contact not found"))
            }
            return nil
        }
    }

    private let state: Mutex<State>
    private let release: MeerkatRelease

    init(rows: [[String: Any]], contacts: [Int: String], release: MeerkatRelease) {
        self.release = release
        var table: [UInt: JSONObject] = [:]
        for row in rows.map(jsonObject) {
            if case .integer(let id)? = row["ID"] { table[UInt(id)] = row }
        }
        state = Mutex(State(rows: table, contacts: contacts))
    }

    func row(_ id: UInt) -> JSONObject? { state.withLock { $0.rows[id] } }

    func edit(_ id: UInt, touch: Bool, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var row = state.rows[id] else { return }
            change(&row)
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
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        if route == "GET export", release == .v2 { return .csv(Fixture.export()) }
        return state.withLock { state in
            if route == "GET contacts" {
                let page = state.contacts.keys.sorted().map { id in
                    Fixture.contact(id, state.contacts[id] ?? "", relationships: state.owned(by: id).map(plain))
                }
                return .init(status: 200, body: Fixture.page(page, total: page.count))
            }
            if route == "POST contacts" {
                guard case .string(let first)? = RelationshipServer.body(request)["firstname"], !first.isEmpty else {
                    return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "firstname is required"))
                }
                let id = (state.contacts.keys.max() ?? 0) + 1
                state.contacts[id] = first
                let contact = jsonObject(Fixture.contact(id, first, relationships: nil))
                return .init(status: 201, body: encode(["contact": .object(contact)]))
            }
            if let match = route.wholeMatch(of: /(GET|POST) contacts\/(\d+)\/relationships/) {
                let owner = Int(match.2) ?? 0
                guard state.contacts[owner] != nil else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                if method == "GET" {
                    let rows = state.owned(by: owner).map { JSONValue.object(state.render($0)) }
                    return .init(status: 200, body: encode(["relationships": .array(rows)]))
                }
                let body = RelationshipServer.body(request)
                if let refusal = state.refusal(body) { return refusal }
                state.nextID += 1
                var row = jsonObject(Fixture.relationship(Int(state.nextID), owner: owner, type: "", name: ""))
                setFields(&row, from: body)
                state.rows[state.nextID] = row
                return .init(status: 201, body: encode(["relationship": .object(row)]))
            }
            guard let match = route.wholeMatch(of: /(PUT|DELETE) contacts\/\d+\/relationships\/(\d+)/),
                  var row = state.rows[UInt(match.2) ?? 0]
            else { return .init(status: 404, body: Fixture.error("NOT_FOUND", "Relationship not found")) }
            let id = UInt(match.2) ?? 0
            if method == "DELETE" {
                state.rows[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Relationship deleted"]))
            }
            let body = RelationshipServer.body(request)
            if let refusal = state.refusal(body) { return refusal }
            setFields(&row, from: body)
            state.touch(&row)
            state.rows[id] = row
            return .init(status: 200, body: encode(row))
        }
    }

    private func setFields(_ row: inout JSONObject, from body: JSONObject) {
        let dates = release == .v2 ? ["start_date", "end_date"] : []
        for key in ["name", "type", "gender", "birthday"] + dates { row[key] = body[key] ?? .string("") }
        row["related_contact_id"] = body["related_contact_id"] ?? .null
    }
}

extension RelationshipServer {
    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}

private func plain(_ object: JSONObject) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: encode(object)) as! [String: Any]
}
