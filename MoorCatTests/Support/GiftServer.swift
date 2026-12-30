import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat 2.0's gift endpoints over an in-memory table, plus `users/me`, an empty journal, no
/// activities, one page of contacts and the export that holds the gifts, so a refresh works too. As
/// Meerkat's handlers do: every reply is the bare gift, a POST's with status 200; a contact's list
/// holds the gifts they share, in `date DESC, id DESC` order; POST and PUT trim the title and the
/// link, set every field from the body, and answer 400 for no title, an unknown status, a date that
/// is no date or no `contact_ids`, and 404 for an unknown contact; a PUT moves `UpdatedAt`.
final class GiftServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: GiftTable

    /// `contacts` maps each contact id to its first name.
    init(gifts: [[String: Any]], contacts: [Int: String], middleware: Middleware? = nil) {
        let table = GiftTable(gifts: gifts, contacts: contacts)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    func gift(_ id: UInt) -> JSONObject? { table.gift(id) }
    func contacts(_ id: UInt) -> [Int]? { table.gift(id).map(GiftTable.contactIDs) }
    /// Changes a stored gift the way another client's write would, except `UpdatedAt`.
    func edit(_ id: UInt, _ change: (inout JSONObject) -> Void) { table.edit(id, change) }
    /// Renames a contact, which changes no gift.
    func rename(_ contact: Int, to name: String) { table.rename(contact, to: name) }

    var writes: [String] {
        requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
    }

    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}

private final class GiftTable: Sendable {
    private struct State {
        var gifts: [UInt: JSONObject]
        var contacts: [Int: String]
        var nextID: UInt = 100
        var clock = 0

        /// As a reply shows it: each contact with its name of now.
        func render(_ gift: JSONObject) -> JSONObject {
            var gift = gift
            gift["contacts"] = .array(GiftTable.contactIDs(gift).map { id in
                .object(["ID": .integer(Int64(id)), "firstname": .string(contacts[id] ?? ""), "lastname": .string("Smith"),
                         "nickname": .string(""), "circles": .array([])])
            })
            return gift
        }

        var sorted: [JSONObject] {
            func date(_ gift: JSONObject) -> String { if case .string(let date)? = gift["date"] { date } else { "" } }
            return gifts.sorted { a, b in
                let (x, y) = (date(a.value), date(b.value))
                return x != y ? x > y : a.key > b.key
            }.map(\.value)
        }
    }

    private let state: Mutex<State>

    init(gifts: [[String: Any]], contacts: [Int: String]) {
        var table: [UInt: JSONObject] = [:]
        for gift in gifts.map(jsonObject) {
            if case .integer(let id)? = gift["ID"] { table[UInt(id)] = gift }
        }
        state = Mutex(State(gifts: table, contacts: contacts))
    }

    func gift(_ id: UInt) -> JSONObject? { state.withLock { $0.gifts[id] } }
    func rename(_ contact: Int, to name: String) { state.withLock { $0.contacts[contact] = name } }

    func edit(_ id: UInt, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var gift = state.gifts[id] else { return }
            change(&gift)
            state.gifts[id] = gift
        }
    }

    static func contactIDs(_ gift: JSONObject) -> [Int] {
        guard case .array(let contacts)? = gift["contacts"] else { return [] }
        return contacts.compactMap { contact in
            if case .object(let contact) = contact, case .integer(let id)? = contact["ID"] { Int(id) } else { nil }
        }
    }

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: Fixture.user(.v2)) }
        if route == "GET users/birthday-circle-filter" { return .init(status: 200, body: Fixture.birthdayFilter()) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        return state.withLock { state in
            if route == "GET contacts" {
                let page = state.contacts.keys.sorted().map { Fixture.contact($0, state.contacts[$0] ?? "") }
                return .init(status: 200, body: Fixture.page(page, total: page.count))
            }
            if route == "GET export" {
                return .csv(Fixture.export(gifts: state.sorted.map { gift in
                    try! JSONSerialization.jsonObject(with: encode(gift)) as! [String: Any]
                }))
            }
            if let match = route.wholeMatch(of: /GET contacts\/(\d+)\/gifts/) {
                let contact = Int(match.1) ?? 0
                guard state.contacts[contact] != nil else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                let own = state.sorted.filter { Self.contactIDs($0).contains(contact) }
                return .init(status: 200, body: encode(["gifts": .array(own.map { .object(state.render($0)) })]))
            }
            var id: UInt
            var gift: JSONObject
            if route == "POST gifts" {
                id = state.nextID + 1
                gift = jsonObject(Fixture.gift(Int(id), "", for: []))
            } else {
                guard let match = route.wholeMatch(of: /(?:GET|PUT|DELETE) gifts\/(\d+)/), let key = UInt(match.1),
                      let stored = state.gifts[key]
                else { return .init(status: 404, body: Fixture.error("NOT_FOUND", "Gift not found")) }
                (id, gift) = (key, stored)
            }
            switch method {
            case "GET":
                return .init(status: 200, body: encode(state.render(gift)))
            case "DELETE":
                state.gifts[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Gift deleted"]))
            default:
                let body = GiftServer.body(request)
                if let refusal = Self.refusal(body, contacts: Set(state.contacts.keys)) { return refusal }
                for key in ["title", "url"] {
                    guard case .string(let text)? = body[key] else { continue }
                    gift[key] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                for key in ["description", "date", "status"] { gift[key] = body[key] ?? .string("") }
                gift["contacts"] = .array(Self.ids(body["contact_ids"]).map { .object(["ID": .integer(Int64($0))]) })
                state.clock += 1
                gift["UpdatedAt"] = .string("2026-12-29T10:00:\(String(format: "%02d", state.clock))Z")
                state.gifts[id] = gift
                state.nextID = max(state.nextID, id)
                return .init(status: 200, body: encode(state.render(gift)))
            }
        }
    }

    private static func refusal(_ body: JSONObject, contacts: Set<Int>) -> StubServer.Reply? {
        func refused(_ field: String) -> StubServer.Reply {
            .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "Request validation failed",
                                                   details: [field: "\(field) is not valid"]))
        }
        guard case .string(let title)? = body["title"],
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return refused("title") }
        guard case .string(let status)? = body["status"], ["idea", "given", "received"].contains(status)
        else { return refused("status") }
        if case .string(let date)? = body["date"], !date.isEmpty, PeriodDate(meerkat: date) == nil { return refused("date") }
        let ids = ids(body["contact_ids"])
        guard !ids.isEmpty else { return refused("contact_ids") }
        guard contacts.isSuperset(of: ids) else {
            return .init(status: 404, body: Fixture.error("NOT_FOUND", "One or more contacts not found"))
        }
        return nil
    }

    private static func ids(_ value: JSONValue?) -> [Int] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap { if case .integer(let id) = $0 { Int(id) } else { nil } }
    }
}
