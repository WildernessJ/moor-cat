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
/// - `DELETE /contacts/:id` replies `{"message": "Contact deleted"}`. On 1.8.0 it removes the contact;
///   on 2.0 it moves the contact to the trash with its preloads.
/// - On 2.0, `GET /trash/contacts` lists the trash, newest deletion first; `POST
///   /trash/contacts/:id/restore` puts a contact back as it was; `DELETE /trash/contacts/:id` and
///   `DELETE /trash/contacts` delete for good. An id that is not in the trash answers 404, as each
///   trash route does on 1.8.0.
/// - On 2.0, `DELETE /contacts/:id/profile_picture` empties `photo` and `photo_thumbnail` and replies
///   with the bare contact, also for a contact with no photo.
/// - `POST /contacts/:id/archive` deletes the contact's reminders and sets `archived`; `/unarchive`
///   clears it. Both reply with the bare contact, as the update does.
/// - On 2.0, `POST /contacts/bulk-update` applies one change to every listed contact and replies
///   `{"updated", "kept"}`. It skips an id in the trash. An unknown id is a 404 that changes none. Circle
///   names that differ only in case are one circle. It leaves out the job history.
final class ContactServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) throws -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let table: ContactTable

    /// Each contact is a `Fixture.contact`; its `notes`, `reminders` and `employment_histories`
    /// are its preloads. Meerkat 2.0 has `note` and `pronouns`, trims the pronouns and the gender, and has
    /// no `anniversary`.
    init(contacts: [[String: Any]], customFieldNames: [String]? = nil, release: MeerkatRelease = .v1,
         selfContact: Int? = nil, retentionDays: Int = 30, middleware: Middleware? = nil) {
        let table = ContactTable(contacts: contacts, release: release, retentionDays: retentionDays,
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
    /// A delete and a permanent delete by another client.
    func trash(_ id: Int) { table.trash(id) }
    func purge(_ id: Int) { table.purge(id) }
    /// Newest deletion first.
    var trashedIDs: [Int] { table.trashedIDs }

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
        var trashed: [(id: Int, contact: JSONObject, deletedAt: Date)] = []
        var deletions = 0

        mutating func moveToTrash(_ id: Int) {
            guard let contact = contacts.removeValue(forKey: id) else { return }
            deletions += 1
            trashed.insert((id, contact, Date(timeIntervalSince1970: 1_796_990_400.25 + Double(deletions))), at: 0)
        }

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
    private let retentionDays: Int

    init(contacts: [[String: Any]], release: MeerkatRelease, retentionDays: Int, me: Data) {
        let rows = contacts.map { Self.asSent(jsonObject($0), by: release) }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { row -> (Int, JSONObject) in
            guard case .integer(let id)? = row["ID"] else { fatalError("a contact needs an ID") }
            return (Int(id), row)
        })
        state = Mutex(State(contacts: byID, nextID: (byID.keys.max() ?? 0) + 1))
        self.me = me
        self.release = release
        self.retentionDays = retentionDays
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

    func trash(_ id: Int) { state.withLock { $0.moveToTrash(id) } }
    func purge(_ id: Int) { state.withLock { $0.trashed.removeAll { $0.id == id } } }
    var trashedIDs: [Int] { state.withLock { $0.trashed.map(\.id) } }

    var uploads: [String: Data] { state.withLock { $0.uploads } }

    /// A thumbnail Meerkat would make: a data URL, as the list sends it.
    static let thumbnail = "data:image/jpeg;base64," + Fixture.jpeg(48).base64EncodedString()

    func respond(_ request: URLRequest) throws -> StubServer.Reply {
        let method = request.httpMethod ?? "GET"
        let route = "\(method) " + StubServer.path(request).replacingOccurrences(of: "/api/v1/", with: "")
        if route == "GET users/me" { return .init(status: 200, body: me) }
        if route == "GET users/birthday-circle-filter", release == .v2 { return .init(status: 200, body: Fixture.birthdayFilter()) }
        if route == "GET activities" { return .init(status: 200, body: Fixture.activities([])) }
        if route == "GET notes" { return .init(status: 200, body: Fixture.journal([])) }
        if route == "GET export", release == .v2 { return .csv(Fixture.export()) }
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
            if release == .v2, let reply = trashReply(route, &state) { return reply }
            if release == .v2, route == "POST contacts/bulk-update" { return bulkReply(ContactServer.body(request), &state) }
            if let match = route.wholeMatch(of: /POST contacts\/(\d+)\/profile_picture/), let id = Int(match.1) {
                guard var contact = state.contacts[id] else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                if let jpeg = StubServer.jpegPart("photo", of: request) {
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
            if release == .v2, let match = route.wholeMatch(of: /DELETE contacts\/(\d+)\/profile_picture/),
               let id = Int(match.1) {
                guard state.contacts[id] != nil else {
                    return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
                }
                state.contacts[id]?["photo"] = .string("")
                state.contacts[id]?["photo_thumbnail"] = .string("")
                state.touch(id)
                var reply = (state.contacts[id] ?? [:]).filter { !Self.preloads.contains($0.key) }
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
                switch release {
                case .v1: state.contacts[id] = nil
                case .v2: state.moveToTrash(id)
                }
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

    /// Nil when the route is not a trash route.
    private func trashReply(_ route: String, _ state: inout State) -> StubServer.Reply? {
        let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        switch route {
        case "GET trash/contacts":
            let contacts = state.trashed.map { row -> JSONValue in
                let purgeAt = row.deletedAt.addingTimeInterval(Double(retentionDays) * 86_400)
                return .object(row.contact.filter { ["ID", "firstname", "lastname", "nickname"].contains($0.key) }
                    .merging(["deleted_at": .string(row.deletedAt.formatted(time)),
                              "purge_at": retentionDays > 0 ? .string(purgeAt.formatted(time)) : .null]) { $1 })
            }
            return .init(status: 200, body: encode(["contacts": .array(contacts),
                                                    "retention_days": .integer(Int64(retentionDays))]))
        case "DELETE trash/contacts":
            let purged = state.trashed.count
            state.trashed = []
            return .init(status: 200, body: encode(["purged": .integer(Int64(purged))]))
        default:
            break
        }
        let id: Int?, restores: Bool
        if let match = route.wholeMatch(of: /POST trash\/contacts\/(\d+)\/restore/) {
            (id, restores) = (Int(match.1), true)
        } else if let match = route.wholeMatch(of: /DELETE trash\/contacts\/(\d+)/) {
            (id, restores) = (Int(match.1), false)
        } else {
            return nil
        }
        guard let index = state.trashed.firstIndex(where: { $0.id == id }) else {
            return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
        }
        let row = state.trashed.remove(at: index)
        if restores { state.contacts[row.id] = row.contact }
        return .init(status: 200, body: encode(["message": .string(restores ? "Contact restored" : "Contact deleted for good")]))
    }

    /// As `bulkUpdateContacts` of Meerkat 2.0.1 (contact_bulk_controller.go).
    private func bulkReply(_ body: JSONObject, _ state: inout State) -> StubServer.Reply {
        func texts(_ value: JSONValue?) -> [String] {
            guard case .array(let items)? = value else { return [] }
            return items.compactMap { if case .string(let text) = $0 { text } else { nil } }
        }
        func has(_ circles: [String], _ name: String) -> Bool { circles.contains { $0.lowercased() == name.lowercased() } }
        guard case .array(let sent)? = body["contact_ids"] else {
            return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "Request validation failed"))
        }
        let ids = Set(sent.compactMap { if case .integer(let id) = $0 { Int(id) } else { nil } })
        guard ids.allSatisfy({ id in state.contacts[id] != nil || state.trashed.contains { $0.id == id } }) else {
            return .init(status: 404, body: Fixture.error("NOT_FOUND", "Contact not found"))
        }
        let (added, removed) = (texts(body["add_circles"]), texts(body["remove_circles"]))
        var updated = 0, kept = 0
        for id in ids {
            guard let before = state.contacts[id] else { continue }
            var contact = before, keptOwn = false
            var circles = texts(before["circles"]).filter { !has(removed, $0) }
            for name in added where !has(circles, name) { circles.append(name) }
            if circles != texts(before["circles"]) { contact["circles"] = .array(circles.map(JSONValue.string)) }
            func set(_ value: JSONValue, over own: JSONValue?, _ store: () -> Void) {
                if body["only_empty"] == .bool(true), let own, own != .string("") {
                    keptOwn = keptOwn || own != value
                } else {
                    store()
                }
            }
            for key in Self.jobKeys + ["work_information", "how_we_met", "food_preference"] {
                if let value = body[key] { set(value, over: before[key]) { contact[key] = value } }
            }
            if let city = body["city"] {
                var addresses: [JSONValue] = if case .array(let held)? = before["addresses"] { held } else { [] }
                var address: JSONObject = if case .object(let first)? = addresses.first { first } else {
                    ["type": .string("home"), "street": before["address"] ?? .string(""), "city": .string(""),
                     "region": .string(""), "postal": .string(""), "country": .string("")]
                }
                set(city, over: addresses.isEmpty ? before["address"] : address["city"]) {
                    address["city"] = city
                    addresses = [.object(address)] + addresses.dropFirst()
                    contact["addresses"] = .array(addresses)
                }
            }
            if let archived = body["archived"] {
                if archived == .bool(true), before["archived"] != archived { contact["reminders"] = .array([]) }
                contact["archived"] = archived
            }
            if keptOwn { kept += 1 }
            guard contact != before else { continue }
            state.contacts[id] = contact
            state.touch(id)
            updated += 1
        }
        return .init(status: 200, body: encode(["updated": .integer(Int64(updated)), "kept": .integer(Int64(kept))]))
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
