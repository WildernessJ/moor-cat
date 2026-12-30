import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat 2.0's life event endpoints over an in-memory table, plus `users/me`, an empty journal, one
/// page of contacts with no life events in it, and the export that holds them, so a refresh works
/// too. As Meerkat's handlers do: the contact's list is the only GET; a POST, PUT or DELETE answers
/// 404 for an event that isn't that contact's; POST and PUT trim the type and reply wrapped; a PUT
/// sets all three fields from the body; an empty type is a 400, and so is a date that is no real day,
/// on a PUT only when it differs from the stored one. An event has no `UpdatedAt`.
final class LifeEventServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: LifeEventTable

    /// `contacts` maps each contact id to its first name.
    init(events: [[String: Any]], contacts: [Int: String], middleware: Middleware? = nil) {
        let table = LifeEventTable(events: events, contacts: contacts)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    func event(_ id: UInt) -> JSONObject? { table.event(id) }
    /// Changes a stored event the way another client's write would.
    func edit(_ id: UInt, _ change: (inout JSONObject) -> Void) { table.edit(id, change) }
    func remove(_ id: UInt) { table.remove(id) }

    var writes: [String] {
        requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
    }

    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}

private final class LifeEventTable: Sendable {
    private struct State {
        var events: [UInt: JSONObject]
        var nextID: UInt = 100

        func owned(by contact: Int) -> [JSONObject] {
            events.keys.sorted().compactMap { events[$0] }.filter { $0["contact_id"] == .integer(Int64(contact)) }
        }
    }

    private let state: Mutex<State>
    private let contacts: [Int: String]

    init(events: [[String: Any]], contacts: [Int: String]) {
        var table: [UInt: JSONObject] = [:]
        for event in events.map(jsonObject) {
            if case .integer(let id)? = event["ID"] { table[UInt(id)] = event }
        }
        state = Mutex(State(events: table))
        self.contacts = contacts
    }

    func event(_ id: UInt) -> JSONObject? { state.withLock { $0.events[id] } }

    func edit(_ id: UInt, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var event = state.events[id] else { return }
            change(&event)
            state.events[id] = event
        }
    }

    func remove(_ id: UInt) { state.withLock { _ = $0.events.removeValue(forKey: id) } }

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: Fixture.user(.v2)) }
        if route == "GET users/birthday-circle-filter" { return .init(status: 200, body: Fixture.birthdayFilter()) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        if route == "GET contacts" {
            let page = contacts.keys.sorted().map { Fixture.contact($0, contacts[$0] ?? "") }
            return .init(status: 200, body: Fixture.page(page, total: page.count))
        }
        return state.withLock { state in
            if route == "GET export" {
                return .csv(Fixture.export(state.events.keys.sorted().compactMap { state.events[$0] }.map { event in
                    try! JSONSerialization.jsonObject(with: encode(event)) as! [String: Any]
                }))
            }
            if let match = route.wholeMatch(of: /(GET|POST) contacts\/(\d+)\/life-events/) {
                let contact = Int(match.2) ?? 0
                guard contacts[contact] != nil else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                if method == "GET" {
                    let events = state.owned(by: contact).map(JSONValue.object)
                    return .init(status: 200, body: encode(["life_events": .array(events)]))
                }
                let body = LifeEventServer.body(request)
                if let refusal = Self.refusal(body, replacing: nil) { return refusal }
                state.nextID += 1
                var event = jsonObject(Fixture.lifeEvent(Int(state.nextID), owner: contact))
                Self.setFields(&event, from: body)
                state.events[state.nextID] = event
                return .init(status: 201, body: encode(["life_event": .object(event)]))
            }
            guard let match = route.wholeMatch(of: /(PUT|DELETE) contacts\/(\d+)\/life-events\/(\d+)/),
                  let id = UInt(match.3), var event = state.events[id],
                  event["contact_id"] == .integer(Int64(match.2) ?? 0)
            else { return .init(status: 404, body: Fixture.error("NOT_FOUND", "Life event not found")) }
            if method == "DELETE" {
                state.events[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Life event deleted"]))
            }
            let body = LifeEventServer.body(request)
            if let refusal = Self.refusal(body, replacing: event) { return refusal }
            Self.setFields(&event, from: body)
            state.events[id] = event
            return .init(status: 200, body: encode(["life_event": .object(event)]))
        }
    }

    private static func refusal(_ body: JSONObject, replacing stored: JSONObject?) -> StubServer.Reply? {
        guard case .string(let type)? = body["type"], !trimmed(type).isEmpty else {
            return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "Request validation failed",
                                                            details: ["type": "type is required"]))
        }
        if let stored, body["date"] == stored["date"] { return nil }
        guard case .string(let date)? = body["date"], PartialDate(meerkat: date) != nil else {
            return .init(status: 400, body: Fixture.error("INVALID_INPUT", "date is not a date that exists",
                                                            details: ["field": "date"]))
        }
        return nil
    }

    private static func setFields(_ event: inout JSONObject, from body: JSONObject) {
        if case .string(let type)? = body["type"] { event["type"] = .string(trimmed(type)) }
        event["date"] = body["date"]
        event["note"] = body["note"] ?? .string("")
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
