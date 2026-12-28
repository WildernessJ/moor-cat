import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat's three field settings of one account over an in-memory copy, plus the contacts a
/// refresh reads. As Meerkat's handlers do:
/// - `GET /users/me` sends `enabled_contact_fields` and `custom_field_names`, null when never set.
/// - Each PATCH replaces its whole setting, checks no field key, and replies with the new value.
/// - A field key over 50 or a name over 100 code points is a `VALIDATION_ERROR` before anything is stored.
final class FieldSettingsServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    struct Stored: Sendable {
        var release = MeerkatRelease.v1
        var enabled: [String]?
        var names: [String]?
        var hidesEmpty = false
    }

    let stub: StubServer
    private let table: Table

    private final class Table: Sendable {
        let state: Mutex<Stored>
        let contacts: Data
        init(_ stored: Stored, contacts: Data) {
            state = Mutex(stored)
            self.contacts = contacts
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
                                                                 hideEmptyFields: stored.hidesEmpty))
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
                case "GET contacts": return .init(status: 200, body: contacts)
                case "GET activities": return .init(status: 200, body: Fixture.activities([]))
                case "GET notes": return .init(status: 200, body: Fixture.journal([]))
                default: return .init(status: 404, body: Fixture.error("NOT_FOUND", "Route not found"))
                }
            }
        }
    }

    init(_ stored: Stored = Stored(), contacts: [[String: Any]] = [Fixture.contact(1, "Alice")],
         middleware: Middleware? = nil) {
        let table = Table(stored, contacts: Fixture.page(contacts, total: contacts.count))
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
