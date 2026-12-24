import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat 1.8.0's employment history endpoints over an in-memory table, plus `users/me`, an empty
/// journal and one page of contacts that carry their jobs, so a refresh works too. As Meerkat's
/// handlers do: the contact's list is the only GET; a POST, PUT or DELETE answers 404 for a job that
/// isn't that contact's; POST and PUT reply wrapped; a PUT sets the seven input fields from the body
/// and moves `UpdatedAt`; a job with no organization, department, title or role is a 400. Dates are
/// stored as sent, unchecked, and the contact's four job fields are not recomputed: the app never
/// reads them back after a job write.
final class JobServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: JobTable

    /// `contacts` maps each contact id to its first name.
    init(jobs: [[String: Any]], contacts: [Int: String], middleware: Middleware? = nil) {
        let table = JobTable(jobs: jobs, contacts: contacts)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    func job(_ id: UInt) -> JSONObject? { table.job(id) }
    /// Changes a stored job the way another client's write would; `touch: false` leaves `UpdatedAt`.
    func edit(_ id: UInt, touch: Bool = true, _ change: (inout JSONObject) -> Void) { table.edit(id, touch: touch, change) }
    func remove(_ id: UInt) { table.remove(id) }

    var writes: [String] {
        requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
    }

    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}

private final class JobTable: Sendable {
    private struct State {
        var jobs: [UInt: JSONObject]
        var contacts: [Int: String]
        var nextID: UInt = 100
        var clock = 0

        mutating func touch(_ job: inout JSONObject) {
            clock += 1
            job["UpdatedAt"] = .string("2026-12-12T10:00:\(String(format: "%02d", clock))Z")
        }

        func owned(by contact: Int) -> [JSONObject] {
            jobs.keys.sorted().compactMap { jobs[$0] }.filter { $0["contact_id"] == .integer(Int64(contact)) }
        }

        func refusal(_ body: JSONObject) -> StubServer.Reply? {
            let text = ["organization", "department", "job_title", "role"].map { key in
                if case .string(let value)? = body[key] { value } else { "" }
            }
            guard text.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .init(status: 400, body: Fixture.error("INVALID_INPUT", "At least one of organization, "
                + "department, job title or role is required"))
        }
    }

    private let state: Mutex<State>

    init(jobs: [[String: Any]], contacts: [Int: String]) {
        var table: [UInt: JSONObject] = [:]
        for job in jobs.map(jsonObject) {
            if case .integer(let id)? = job["ID"] { table[UInt(id)] = job }
        }
        state = Mutex(State(jobs: table, contacts: contacts))
    }

    func job(_ id: UInt) -> JSONObject? { state.withLock { $0.jobs[id] } }

    func edit(_ id: UInt, touch: Bool, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var job = state.jobs[id] else { return }
            change(&job)
            if touch { state.touch(&job) }
            state.jobs[id] = job
        }
    }

    func remove(_ id: UInt) { state.withLock { _ = $0.jobs.removeValue(forKey: id) } }

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: Fixture.me) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        return state.withLock { state in
            if route == "GET contacts" {
                let page = state.contacts.keys.sorted().map { id in
                    Fixture.contact(id, state.contacts[id] ?? "")
                        .merging(["employment_histories": state.owned(by: id).map(plain)]) { $1 }
                }
                return .init(status: 200, body: Fixture.page(page, total: page.count))
            }
            if let match = route.wholeMatch(of: /(GET|POST) contacts\/(\d+)\/employment-history/) {
                let contact = Int(match.2) ?? 0
                guard state.contacts[contact] != nil else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                if method == "GET" {
                    let jobs = state.owned(by: contact).map(JSONValue.object)
                    return .init(status: 200, body: encode(["employment_history": .array(jobs)]))
                }
                let body = JobServer.body(request)
                if let refusal = state.refusal(body) { return refusal }
                state.nextID += 1
                var job = jsonObject(Fixture.job(Int(state.nextID), owner: contact))
                Self.setFields(&job, from: body)
                state.jobs[state.nextID] = job
                return .init(status: 201, body: encode(["employment_history": .object(job)]))
            }
            guard let match = route.wholeMatch(of: /(PUT|DELETE) contacts\/(\d+)\/employment-history\/(\d+)/),
                  let id = UInt(match.3), var job = state.jobs[id],
                  job["contact_id"] == .integer(Int64(match.2) ?? 0)
            else { return .init(status: 404, body: Fixture.error("NOT_FOUND", "Employment history entry not found")) }
            if method == "DELETE" {
                state.jobs[id] = nil
                return .init(status: 200, body: Fixture.json(["message": "Employment history entry deleted"]))
            }
            let body = JobServer.body(request)
            if let refusal = state.refusal(body) { return refusal }
            Self.setFields(&job, from: body)
            state.touch(&job)
            state.jobs[id] = job
            return .init(status: 200, body: encode(["employment_history": .object(job)]))
        }
    }

    /// Go decodes a missing key as "".
    private static func setFields(_ job: inout JSONObject, from body: JSONObject) {
        for key in ["organization", "department", "job_title", "role", "start_date", "end_date", "notes"] {
            job[key] = body[key] ?? .string("")
        }
    }
}

private func plain(_ object: JSONObject) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: encode(object)) as! [String: Any]
}
