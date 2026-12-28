import Foundation
import Synchronization
@testable import MoorCat

/// Meerkat 1.8.0's contact endpoints over an in-memory table, plus `users/me` and an empty
/// journal, so a refresh works too. As Meerkat's handlers do:
/// - `GET /contacts/:id` adds the preloads (`relationships` always, the others when not empty) and
///   no `photo_thumbnail`; the list adds `photo_thumbnail`, the preloads only on `includes=`, and
///   leaves archived contacts out unless `include_archived=true`. It sorts by id (`order`, default
///   desc) and pages with `page` and `limit` (default 25).
/// - A PUT sets every `ContactInput` key from the body, a missing one to its zero value, except
///   that a blank organization, department, job title or role keeps the stored one. Then, as
///   `BeforeSave` does, `email`, `phone` and `address` take the first entry of a non-empty list.
///   It moves `UpdatedAt` and replies with the bare contact (`relationships` null).
/// - A POST does the same to a new contact and replies `{"message", "contact"}`.
/// - Both refuse a blank `firstname` with `VALIDATION_ERROR`, before they store anything.
/// - `POST /contacts/:id/profile_picture` with a multipart `photo` part that starts like a JPEG
///   stores it under a new `<n>_photo.jpg` name, sets a thumbnail, and replies with the bare
///   contact, which has no `photo_thumbnail`. Without that part it replies with the contact
///   unchanged, as Meerkat does.
/// - `DELETE /contacts/:id` removes the contact and replies `{"message": "Contact deleted"}`.
/// - `POST /contacts/:id/archive` deletes the contact's reminders and sets `archived`; `/unarchive`
///   clears it. Both reply with the bare contact, as the update does.
final class ContactServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: ContactTable

    /// Each contact is a `Fixture.contact`; its `notes`, `reminders` and `employment_histories`
    /// are its preloads. Meerkat 2.0 has `note` and `pronouns`, trims the pronouns and the gender, and has
    /// no `anniversary`.
    init(contacts: [[String: Any]], customFieldNames: [String]? = nil, release: MeerkatRelease = .v1,
         selfContact: Int? = nil, middleware: Middleware? = nil) {
        let table = ContactTable(contacts: contacts, release: release,
                                 me: Fixture.user(release, customFieldNames: customFieldNames, selfContact: selfContact))
        self.table = table
        stub = StubServer { request in
            if let middleware { return try middleware(request, table.respond) }
            return try table.respond(request)
        }
    }

    var requests: [URLRequest] { stub.requests }
    func client() -> MeerkatClient { stub.client() }
    var credentials: Credentials { stub.credentials }
    /// The stored contact without its preloads.
    func contact(_ id: Int) -> JSONObject? { table.contact(id) }
    /// Changes a stored contact the way another client's write would; `touch: false` leaves
    /// `UpdatedAt`, as adding a note does.
    func edit(_ id: Int, touch: Bool = true, _ change: (inout JSONObject) -> Void) { table.edit(id, touch: touch, change) }
    func remove(_ id: Int) { table.remove(id) }

    /// The bytes of each stored upload, by the name it got.
    var uploads: [String: Data] { table.uploads }

    var writes: [String] {
        requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
    }
}

private final class ContactTable: Sendable {
    private struct State {
        var contacts: [Int: JSONObject]
        var nextID: Int
        var clock = 0
        var uploads: [String: Data] = [:]

        mutating func touch(_ id: Int) {
            clock += 1
            contacts[id]?["UpdatedAt"] = .string("2026-12-12T10:00:\(String(format: "%02d", clock))Z")
        }
    }

    static let preloads = ["notes", "activities", "reminders", "employment_histories"]
    /// `ContactInput`'s keys, with their zero values.
    private static let commonKeys: JSONObject = [
        "firstname": .string(""), "lastname": .string(""), "nickname": .string(""), "gender": .string(""),
        "email": .string(""), "phone": .string(""), "birthday": .string(""), "address": .string(""),
        "how_we_met": .string(""), "food_preference": .string(""), "work_information": .string(""),
        "contact_information": .string(""), "circles": .null, "custom_fields": .null, "emails": .null,
        "phones": .null, "addresses": .null, "urls": .null, "impps": .null, "prefix": .string(""),
        "middle_name": .string(""), "suffix": .string(""), "is_deceased": .bool(false),
        "deceased_date": .string(""),
    ]
    private static func inputKeys(_ release: MeerkatRelease) -> JSONObject {
        switch release {
        case .v1: commonKeys.merging(["anniversary": .string("")]) { $1 }
        case .v2: commonKeys.merging(["note": .string(""), "pronouns": .string("")]) { $1 }
        }
    }

    static let jobKeys = ["organization", "department", "job_title", "role"]

    private let state: Mutex<State>
    private let me: Data
    private let release: MeerkatRelease

    init(contacts: [[String: Any]], release: MeerkatRelease, me: Data) {
        let rows = contacts.map { Self.asSent(jsonObject($0), by: release) }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { row -> (Int, JSONObject) in
            guard case .integer(let id)? = row["ID"] else { fatalError("a contact needs an ID") }
            return (Int(id), row)
        })
        state = Mutex(State(contacts: byID, nextID: (byID.keys.max() ?? 0) + 1))
        self.me = me
        self.release = release
    }

    /// The contact with the keys the release has.
    private static func asSent(_ contact: JSONObject, by release: MeerkatRelease) -> JSONObject {
        guard release == .v2 else { return contact }
        var contact = contact
        contact["anniversary"] = nil
        return ["note": .string(""), "pronouns": .string("")].merging(contact) { $1 }
    }

    func contact(_ id: Int) -> JSONObject? {
        state.withLock { state in state.contacts[id].map { $0.filter { !Self.preloads.contains($0.key) } } }
    }

    func edit(_ id: Int, touch: Bool, _ change: (inout JSONObject) -> Void) {
        state.withLock { state in
            guard var contact = state.contacts[id] else { return }
            change(&contact)
            state.contacts[id] = contact
            if touch { state.touch(id) }
        }
    }

    func remove(_ id: Int) { state.withLock { _ = $0.contacts.removeValue(forKey: id) } }

    var uploads: [String: Data] { state.withLock { $0.uploads } }

    /// A thumbnail Meerkat would make: a data URL, as the list sends it.
    static let thumbnail = "data:image/jpeg;base64," + Fixture.jpeg(48).base64EncodedString()

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: me) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        let query = Dictionary(
            (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { _, last in last })
        return state.withLock { state in
            switch route {
            case "GET contacts":
                let includes = Set((query["includes"] ?? "").split(separator: ",").map(String.init))
                let archived = query["include_archived"] == "true"
                var ids = state.contacts.keys.sorted()
                if query["order"] ?? "desc" == "desc" { ids.reverse() }
                let listed = ids.compactMap { state.contacts[$0] }.filter { archived || $0["archived"] != .bool(true) }
                let limit = Int(query["limit"] ?? "") ?? 25
                let page = Int(query["page"] ?? "") ?? 1
                let items = listed.dropFirst((page - 1) * limit).prefix(limit).map { contact -> JSONValue in
                    var item = contact.filter { key, _ in
                        !Self.preloads.contains(key) || includes.contains(key == "employment_histories" ? "employment_history" : key)
                    }
                    item["relationships"] = includes.contains("relationships") ? .array([]) : .null
                    item["photo_thumbnail"] = contact["photo_thumbnail"] ?? .string("")
                    return .object(item)
                }
                return .init(status: 200, body: encode([
                    "contacts": .array(items), "total": .integer(Int64(listed.count)),
                    "page": .integer(Int64(page)), "limit": .integer(Int64(limit)),
                ]))
            case "POST contacts":
                let body = ContactServer.body(request)
                if let refused = Self.refusal(body) { return refused }
                let id = state.nextID
                state.nextID += 1
                var contact = Self.asSent(jsonObject(Fixture.contact(id, "", last: "")), by: release)
                contact["photo_thumbnail"] = nil
                contact["relationships"] = .null
                apply(body, to: &contact, creating: true)
                state.contacts[id] = contact
                state.touch(id)
                let stored = state.contacts[id] ?? [:]
                return .init(status: 201, body: encode(["message": .string("Contact created successfully"),
                                                        "contact": .object(stored)]))
            default:
                break
            }
            if let match = route.wholeMatch(of: /POST contacts\/(\d+)\/profile_picture/), let id = Int(match.1) {
                guard var contact = state.contacts[id] else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                if let jpeg = Self.photoPart(of: request) {
                    let name = "\(state.uploads.count + 1)_photo.jpg"
                    state.uploads[name] = jpeg
                    contact["photo"] = .string(name)
                    contact["photo_thumbnail"] = .string(Self.thumbnail)
                    state.contacts[id] = contact
                    state.touch(id)
                }
                var reply = (state.contacts[id] ?? [:]).filter { !Self.preloads.contains($0.key) }
                reply["photo_thumbnail"] = nil
                reply["relationships"] = .null
                return .init(status: 200, body: encode(reply))
            }
            if let match = route.wholeMatch(of: /POST contacts\/(\d+)\/(archive|unarchive)/), let id = Int(match.1) {
                guard state.contacts[id] != nil else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                let archived = match.2 == "archive"
                if archived { state.contacts[id]?["reminders"] = .array([]) }
                state.contacts[id]?["archived"] = .bool(archived)
                state.touch(id)
                var reply = (state.contacts[id] ?? [:]).filter { !Self.preloads.contains($0.key) }
                reply["photo_thumbnail"] = nil
                reply["relationships"] = .null
                return .init(status: 200, body: encode(reply))
            }
            guard let match = route.wholeMatch(of: /(GET|PUT|DELETE) contacts\/(\d+)/), let id = Int(match.2),
                  var contact = state.contacts[id]
            else { return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found")) }
            if method == "DELETE" {
                state.contacts[id] = nil
                return .init(status: 200, body: encode(["message": .string("Contact deleted")]))
            }
            if method == "GET" {
                contact["photo_thumbnail"] = nil
                contact["relationships"] = .array([])
                for key in Self.preloads where contact[key] == .array([]) { contact[key] = nil }
                return .init(status: 200, body: encode(contact))
            }
            let body = ContactServer.body(request)
            if let refused = Self.refusal(body) { return refused }
            apply(body, to: &contact, creating: false)
            state.contacts[id] = contact
            state.touch(id)
            var reply = (state.contacts[id] ?? [:]).filter { !Self.preloads.contains($0.key) }
            reply["photo_thumbnail"] = nil
            reply["relationships"] = .null
            return .init(status: 200, body: encode(reply))
        }
    }

    /// The bytes of the multipart part named `photo`, when they start like a JPEG.
    static func photoPart(of request: URLRequest) -> Data? {
        guard let type = request.value(forHTTPHeaderField: "Content-Type"),
              let boundary = type.firstMatch(of: /^multipart\/form-data; boundary=(.+)$/)?.1,
              let body = request.httpBody
        else { return nil }
        let delimiter = Data("\r\n--\(boundary)".utf8)
        for part in (Data("\r\n".utf8) + body).split(separator: delimiter) {
            guard let end = part.firstRange(of: Data("\r\n\r\n".utf8)) else { continue }
            let headers = String(decoding: part[part.startIndex..<end.lowerBound], as: UTF8.self)
            let content = Data(part[end.upperBound...])
            if headers.contains("name=\"photo\""), content.starts(with: [0xFF, 0xD8, 0xFF]) { return content }
        }
        return nil
    }

    private static func refusal(_ body: JSONObject) -> StubServer.Reply? {
        guard case .string(let first)? = body["firstname"], !first.isEmpty else {
            return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "Request validation failed",
                                                            details: ["Firstname": "Firstname is required"]))
        }
        return nil
    }

    private func apply(_ body: JSONObject, to contact: inout JSONObject, creating: Bool) {
        for (key, zero) in Self.inputKeys(release) { contact[key] = body[key] ?? zero }
        for key in ["gender", "pronouns"] where release == .v2 {
            if case .string(let text)? = contact[key] { contact[key] = .string(text.trimmingCharacters(in: .whitespaces)) }
        }
        for key in Self.jobKeys {
            let sent = body[key] ?? .string("")
            if creating || sent != .string("") { contact[key] = sent }
        }
        for (list, legacy, first) in [("emails", "email", "value"), ("phones", "phone", "value")] {
            if case .array(let items)? = contact[list], case .object(let entry)? = items.first {
                contact[legacy] = entry[first] ?? .string("")
            }
        }
        if case .array(let items)? = contact["addresses"], case .object(let entry)? = items.first {
            let parts = ["street", "city", "region", "postal", "country"].compactMap { key -> String? in
                guard case .string(let part)? = entry[key], !part.isEmpty else { return nil }
                return part
            }
            contact["address"] = .string(parts.joined(separator: ", "))
        }
    }
}

extension ContactServer {
    static func body(_ request: URLRequest) -> JSONObject { NoteServer.body(request) }
}
