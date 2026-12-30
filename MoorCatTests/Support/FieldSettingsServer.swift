import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat's field settings of one account over an in-memory copy, plus the contacts a
/// refresh reads. As Meerkat's handlers do:
/// - `GET /users/me` sends `enabled_contact_fields` and `custom_field_names`, null when never set.
/// - Each PATCH replaces its whole setting, checks no field key, and replies with the new value.
/// - Meerkat 2.0 also has the hidden contact page sections, where only its own keys are allowed (`pets`
///   stands for one that the app doesn't know), and the contact that is the user:
///   PUT with an id, 404 for an unknown contact, and DELETE. It has the birthday filter too, which only its
///   own GET sends: PATCH trims the circles, drops the repeats, refuses a mode with no circle, and stores
///   none for the mode `all`.
/// - A field key over 50 or a name over 100 code points is a `VALIDATION_ERROR` before anything is stored.
final class FieldSettingsServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    struct Stored: Sendable {
        var release = MeerkatRelease.v1
        var enabled: [String]?
        var names: [String]?
        var hidesEmpty = false
        var hiddenTabs: [String] = []
        var selfContact: Int?
        var birthdayMode = "all"
        var birthdayCircles: [String] = []
    }

    let stub: StubServer
    private let table: Table

    private final class Table: Sendable {
        let state: Mutex<Stored>
        let contacts: Data
        let contactIDs: Set<Int>
        init(_ stored: Stored, contacts: [[String: Any]]) {
            state = Mutex(stored)
            self.contacts = Fixture.page(contacts, total: contacts.count)
            contactIDs = Set(contacts.compactMap { $0["ID"] as? Int })
        }

        func respond(_ request: URLRequest) throws -> StubServer.Reply {
            let route = "\(request.httpMethod ?? "GET") "
                + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
            let body = StubServer.json(request)
            return state.withLock { stored in
                func strings(_ key: String, max: Int) -> [String]?? {
                    guard let sent = body[key] else { return .some(nil) }
                    if sent is NSNull { return .some(nil) }
                    guard let list = sent as? [String], list.allSatisfy({ $0.unicodeScalars.count <= max }) else { return nil }
                    return list
                }
                let refused = StubServer.Reply(status: 400, body: Fixture.error("VALIDATION_ERROR", "Request validation failed"))
                switch route {
                case "GET users/me":
                    return .init(status: 200, body: Fixture.user(stored.release, enabledFields: stored.enabled, customFieldNames: stored.names,
                                                                 hideEmptyFields: stored.hidesEmpty, hiddenTabs: stored.hiddenTabs,
                                                                 selfContact: stored.selfContact))
                case "PATCH users/enabled-contact-fields":
                    guard let fields = strings("fields", max: 50) else { return refused }
                    stored.enabled = fields
                    return .init(status: 200, body: Fixture.json([
                        "message": "Enabled contact fields updated successfully",
                        "enabled_contact_fields": fields.map { $0 as Any } ?? NSNull(),
                    ]))
                case "PATCH users/custom-fields":
                    guard let names = strings("names", max: 100) else { return refused }
                    stored.names = names
                    return .init(status: 200, body: Fixture.json([
                        "message": "Custom field names updated successfully",
                        "custom_field_names": names.map { $0 as Any } ?? NSNull(),
                    ]))
                case "PATCH users/contact-field-display":
                    guard let hides = body["hide_empty_contact_fields"] as? Bool else { return refused }
                    stored.hidesEmpty = hides
                    return .init(status: 200, body: Fixture.json([
                        "message": "Contact field display updated successfully", "hide_empty_contact_fields": hides,
                    ]))
                case "PATCH users/hidden-contact-tabs" where stored.release == .v2:
                    guard let tabs = body["tabs"] as? [String], Set(tabs).isSubset(of: ["employment_history", "gifts", "pets"])
                    else { return refused }
                    stored.hiddenTabs = tabs
                    return .init(status: 200, body: Fixture.json(["hidden_contact_tabs": tabs]))
                case "PUT users/self-contact" where stored.release == .v2:
                    guard let contact = body["contact_id"] as? Int, contact > 0 else { return refused }
                    guard contactIDs.contains(contact) else {
                        return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                    }
                    stored.selfContact = contact
                    return .init(status: 200, body: Fixture.json(["self_contact_id": contact]))
                case "DELETE users/self-contact" where stored.release == .v2:
                    stored.selfContact = nil
                    return .init(status: 200, body: Fixture.json(["self_contact_id": NSNull()]))
                case "GET users/birthday-circle-filter" where stored.release == .v2:
                    return .init(status: 200, body: Fixture.birthdayFilter(stored.birthdayMode, stored.birthdayCircles))
                case "PATCH users/birthday-circle-filter" where stored.release == .v2:
                    guard let mode = body["mode"] as? String, ["all", "include", "exclude"].contains(mode) else { return refused }
                    var circles: [String] = []
                    for circle in (body["circles"] as? [String] ?? []).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                    where !circle.isEmpty && !circles.contains(where: { $0.lowercased() == circle.lowercased() }) {
                        circles.append(circle)
                    }
                    guard mode == "all" || !circles.isEmpty else {
                        return .init(status: 400, body: Fixture.error("INVALID_INPUT", "Select at least one circle"))
                    }
                    stored.birthdayMode = mode
                    stored.birthdayCircles = mode == "all" ? [] : circles
                    return .init(status: 200, body: Fixture.birthdayFilter(stored.birthdayMode, stored.birthdayCircles))
                case "GET contacts": return .init(status: 200, body: contacts)
                case "GET activities": return .init(status: 200, body: Fixture.activities([]))
                case "GET notes": return .init(status: 200, body: Fixture.journal([]))
                case "GET export" where stored.release == .v2: return .csv(Fixture.export())
                default: return .init(status: 404, body: Fixture.error("NOT_FOUND", "Route not found"))
                }
            }
        }
    }

    init(_ stored: Stored = Stored(), contacts: [[String: Any]] = [Fixture.contact(1, "Alice")],
         middleware: Middleware? = nil) {
        let table = Table(stored, contacts: contacts)
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var stored: Stored { table.state.withLock { $0 } }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }

    /// Each write as `<path under users/> <its JSON body>`, keys sorted.
    var writes: [String] {
        stub.requests.filter { $0.httpMethod != "GET" }.map { request in
            let body = try? JSONSerialization.data(withJSONObject: StubServer.json(request), options: .sortedKeys)
            return StubServer.path(request).replacingOccurrences(of: "/api/v1/users/", with: "")
                + " " + String(decoding: body ?? Data(), as: UTF8.self)
        }
    }
}
