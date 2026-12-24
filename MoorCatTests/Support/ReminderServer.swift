import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat's reminder endpoints over an in-memory table, plus `users/me`, an empty journal and one
/// page of contacts that carry their reminders, so a refresh works too. As Meerkat's handlers do:
/// a POST stores the body's fields (`reoccur_from_completion` true and `by_mail` false when left
/// out); a PUT copies the fields the body has, a flag's false included; every write moves
/// `UpdatedAt`. Complete deletes a `once` reminder and answers without one. A repeating one moves
/// past `today`, and the reply carries it. Each complete logs a completion, except with `skip=true`;
/// a contact's completions can be listed, newest first, and deleted.
final class ReminderServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: ReminderTable

    init(reminders: [[String: Any]], completions: [[String: Any]] = [], contacts: [Int] = [],
         today: CalendarDay = CalendarDay(.now, in: .gmt),
         middleware: Middleware? = nil) {
        let table = ReminderTable(reminders: reminders, completions: completions, contacts: contacts, today: today)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    func reminder(_ id: UInt) -> JSONObject? { table.reminder(id) }
    /// Changes a stored reminder the way another client's write would.
    func edit(_ id: UInt, _ change: (inout JSONObject) -> Void) { table.edit(id, change) }
    func remove(_ id: UInt) { table.remove(id) }
    /// The reminder of each completion the server holds, oldest first: its timeline.
    var completions: [UInt] { table.completions.compactMap { $0["reminder_id"]?.id } }
    var completionIDs: [UInt] { table.completions.compactMap { $0["ID"]?.id } }
    /// For another stub that hands this one its reminder routes.
    func respond(_ request: URLRequest) throws -> StubServer.Reply { try table.respond(request) }

    var posts: [String] {
        requests.filter { $0.httpMethod == "POST" }.map { StubServer.path($0) }
    }
}

private final class ReminderTable: Sendable {
    private struct State {
        var reminders: [UInt: JSONObject]
        var nextID: UInt = 100
        var clock = 0
        /// Oldest first.
        var completions: [JSONObject]
        var nextCompletionID: UInt = 500

        mutating func touch(_ reminder: inout JSONObject) {
            clock += 1
            reminder["UpdatedAt"] = .string("2026-12-11T10:00:\(String(format: "%02d", clock))Z")
        }
    }

    private let state: Mutex<State>
    private let contacts: [Int]
    private let today: CalendarDay

    init(reminders: [[String: Any]], completions: [[String: Any]], contacts: [Int], today: CalendarDay) {
        let rows = reminders.map(jsonObject)
        state = Mutex(State(reminders: Dictionary(uniqueKeysWithValues: rows.map { (Self.id(of: $0), $0) }),
                            completions: completions.map(jsonObject)))
        self.contacts = contacts
        self.today = today
    }

    func reminder(_ id: UInt) -> JSONObject? { state.withLock { $0.reminders[id] } }
    var completions: [JSONObject] { state.withLock { $0.completions } }

    func edit(_ id: UInt, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var reminder = state.reminders[id] else { return }
            change(&reminder)
            state.touch(&reminder)
            state.reminders[id] = reminder
        }
    }

    func remove(_ id: UInt) { state.withLock { _ = $0.reminders.removeValue(forKey: id) } }

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: Fixture.me) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        let all = Array(state.withLock { $0.reminders.values })
        if route == "GET contacts" {
            let page = contacts.map { id in
                Fixture.contact(id, "C\(id)", details: [
                    "reminders": all.filter { Self.owner(of: $0) == UInt(id) }.map(plain),
                ])
            }
            return .init(status: 200, body: Fixture.page(page, total: page.count))
        }
        if let match = route.wholeMatch(of: /GET contacts\/(\d+)\/reminders/) {
            let reminders = all.filter { Self.owner(of: $0) == UInt(match.1) }
            return .init(status: 200, body: Fixture.json(["reminders": reminders.map(plain)]))
        }
        if let match = route.wholeMatch(of: /GET contacts\/(\d+)\/reminder-completions/) {
            guard let contact = Int(match.1), contacts.contains(contact) else {
                return .init(status: 404, body: Fixture.error("NOT_FOUND"))
            }
            let newestFirst = completions.reversed().filter { Self.owner(of: $0) == UInt(contact) }
            return .init(status: 200, body: Fixture.json(["completions": newestFirst.map(plain)]))
        }
        if let match = route.wholeMatch(of: /DELETE reminder-completions\/(\d+)/) {
            return state.withLock { state in
                guard let index = state.completions.firstIndex(where: { $0["ID"]?.id == UInt(match.1) }) else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND"))
                }
                state.completions.remove(at: index)
                return .init(status: 200, body: Fixture.json(["message": "Reminder completion deleted"]))
            }
        }
        if let match = route.wholeMatch(of: /POST contacts\/(\d+)\/reminders/) {
            return create(request, owner: Int(match.1) ?? 0)
        }
        if let match = route.wholeMatch(of: /POST reminders\/(\d+)\/complete/) {
            let skip = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.contains(URLQueryItem(name: "skip", value: "true")) == true
            return complete(UInt(match.1) ?? 0, skip: skip)
        }
        guard let match = route.wholeMatch(of: /(GET|PUT|DELETE) reminders\/(\d+)/) else {
            return .init(status: 404, body: Fixture.error("NOT_FOUND"))
        }
        let id = UInt(match.2) ?? 0
        return state.withLock { state in
            guard var reminder = state.reminders[id] else { return .init(status: 404, body: Fixture.error("NOT_FOUND")) }
            switch method {
            case "GET":
                return .init(status: 200, body: encode(reminder))
            case "PUT":
                let body = ReminderServer.body(request)
                for key in ["message", "remind_at", "recurrence", "by_mail", "reoccur_from_completion", "contact_id"] {
                    if let value = body[key], value != .null { reminder[key] = value }
                }
                state.touch(&reminder)
                state.reminders[id] = reminder
                return .init(status: 200, body: encode(["message": .string("Reminder updated"), "reminder": .object(reminder)]))
            default:
                state.reminders[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Reminder deleted"]))
            }
        }
    }

    private func create(_ request: URLRequest, owner: Int) -> StubServer.Reply {
        let body = ReminderServer.body(request)
        let reminder = state.withLock { state in
            state.nextID += 1
            var reminder = jsonObject(Fixture.reminder(Int(state.nextID), owner: owner, message: "", remindAt: ""))
            for key in ["message", "remind_at", "recurrence"] { reminder[key] = body[key] ?? .string("") }
            reminder["by_mail"] = body["by_mail"] ?? .bool(false)
            reminder["reoccur_from_completion"] = body["reoccur_from_completion"] ?? .bool(true)
            state.reminders[state.nextID] = reminder
            return reminder
        }
        return .init(status: 201, body: encode(["message": .string("Reminder created"), "reminder": .object(reminder)]))
    }

    private func complete(_ id: UInt, skip: Bool) -> StubServer.Reply {
        state.withLock { state in
            guard var reminder = state.reminders[id] else { return .init(status: 404, body: Fixture.error("NOT_FOUND")) }
            if !skip {
                state.nextCompletionID += 1
                var completion = jsonObject(Fixture.completion(
                    Int(state.nextCompletionID), of: Int(id), owner: 0, message: "", at: Date.now.formatted(.iso8601)))
                completion["contact_id"] = reminder["contact_id"]
                completion["message"] = reminder["message"]
                state.completions.append(completion)
            }
            let action = skip ? "skipped" : "completed"
            guard case .string(let recurrence)? = reminder["recurrence"], recurrence != "once" else {
                state.reminders[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Reminder \(action) and deleted"]))
            }
            let fromCompletion = reminder["reoccur_from_completion"] != .bool(false)
            guard case .string(let raw)? = reminder["remind_at"], let due = WireTime.parse(raw) else {
                return .init(status: 500, body: Fixture.error("INTERNAL_ERROR"))
            }
            var next = fromCompletion ? today : CalendarDay(due, in: .gmt)
            repeat { next = Self.advance(next, by: recurrence) } while next <= today
            reminder["remind_at"] = .string(next.wireMidnight)
            reminder["completed"] = .bool(false)
            reminder["email_sent"] = .bool(false)
            reminder["last_sent"] = .string("2026-12-11T10:00:00Z")
            state.touch(&reminder)
            state.reminders[id] = reminder
            return .init(status: 200, body: encode(["message": .string("Reminder \(action) successfully"),
                                                    "reminder": .object(reminder)]))
        }
    }

    private static func advance(_ day: CalendarDay, by recurrence: String) -> CalendarDay {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let start = utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
        let step: DateComponents = switch recurrence {
        case "weekly": DateComponents(day: 7)
        case "monthly": DateComponents(month: 1)
        case "quarterly": DateComponents(month: 3)
        case "six-months": DateComponents(month: 6)
        default: DateComponents(year: 1)
        }
        return CalendarDay(utc.date(byAdding: step, to: start)!, in: .gmt)
    }

    private static func id(of reminder: JSONObject) -> UInt {
        reminder["ID"]?.id ?? 0
    }

    private static func owner(of reminder: JSONObject) -> UInt? {
        reminder["contact_id"]?.id
    }
}

private extension JSONValue {
    var id: UInt? { if case .integer(let id) = self { UInt(id) } else { nil } }
}

extension ReminderServer {
    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}

private func plain(_ object: JSONObject) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: encode(object)) as! [String: Any]
}
