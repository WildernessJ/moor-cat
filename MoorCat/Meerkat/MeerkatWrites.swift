import Foundation

/// What the write layer needs to know about one Meerkat resource: wire facts and pure functions
/// only. No conformance sends a request. One conformance per editing issue (#77 to #83).
protocol EditableResource: Sendable {
    associatedtype Key: Hashable, Sendable
    /// The domain value parsed from one record.
    associatedtype Value: Hashable, Sendable
    /// What the form edits.
    associatedtype Draft: Equatable, Sendable
    /// Where a create goes.
    associatedtype Parent: Hashable, Sendable

    static func locate(_ key: Key) -> Locator
    static func key(of value: Value) -> Key
    static func createPath(in parent: Parent) -> String
    /// The list the failed-POST check reads. It must hold the record a POST of `draft` makes.
    static func list(for draft: Draft, in parent: Parent) -> Locator.List
    /// The keys of `parent`'s records that the snapshot holds. Only to tell a new record from
    /// known ones after a failed POST, never to build a body.
    static func knownKeys(in parent: Parent, of snapshot: Snapshot) -> Set<Key>
    /// The reply's wrapper key (`{"message", "note": {...}}`). A reply without it is read as the
    /// bare record: Meerkat's activity PUT replies bare, its POST wrapped.
    static var replyKey: String { get }
    /// Keys that hold records of another resource (a note's `contact`). They are left out of the
    /// conflict check, because editing the contact is not editing the note, and out of the body.
    /// What they say about this record (an activity's participants) reaches the check through
    /// `draft(of:)`.
    static var expansionKeys: Set<String> { get }

    static func parse(_ record: JSONObject) -> Value?
    static func draft(of value: Value) -> Draft
    /// The form of an existing record before its GET fills it.
    static func newDraft(today: Date) -> Draft
    /// A new record's form. Save needs a change from it, so it must be what the sheet shows first.
    static func newDraft(in parent: Parent, today: Date) -> Draft
    /// Only the keys whose draft value differs from `base`, in wire form.
    static func edits(_ draft: Draft, from base: Draft) -> JSONObject
    /// A create has no server JSON to start from, so its body is the draft (ADR-0011 governs updates).
    static func newRecord(_ draft: Draft, in parent: Parent) -> JSONObject
    /// Why Save is not allowed; empty means it is.
    static func problems(_ draft: Draft) -> [String]
    /// The draft as the server will store it. `update` and `create` send and compare this, so a
    /// row the form holds but the server never keeps (a blank email) can't fail a check.
    static func normalized(_ draft: Draft) -> Draft
    /// The snapshot after a landed write, or nil when only a refresh can tell. Applying it twice
    /// must give what applying it once does: a refresh replays it on data that may hold it already.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<Value>) -> Snapshot?
    /// Where the value's image is; nil for a resource that has none.
    static var imageSlot: ImageSlot<Value>? { get }
}

/// The one image of a note or an activity on Meerkat 2.0. It has its own requests, so it is no part
/// of a draft or a body.
struct ImageSlot<Value>: Sendable {
    let item: @Sendable (Value) -> ImagedItem
    let ref: WritableKeyPath<Value, PhotoRef?> & Sendable
}

/// A resource with a bodiless "complete" action whose outcome is: gone, or changed by the server.
protocol CompletableResource: EditableResource {
    static func completePath(_ key: Key) -> String
    /// The snapshot's value for `key`: what the row the user acted on shows. Only compared with the
    /// server and used to place the result, never to build a body (complete has none).
    static func seen(_ key: Key, in snapshot: Snapshot) -> Value?
    /// True when completing `seen` makes the server delete it.
    static func vanishesOnCompletion(_ seen: Value) -> Bool
    /// True when `latest` is `seen` after one completion landed: every user field equal except the
    /// day, which differs. Not "later": a reminder that counts from completion can move earlier.
    static func isCompletion(of seen: Value, _ latest: Value) -> Bool
}

/// What a POST to `completePath` asks for. Both move a repeating record to its next day and delete a
/// one-time one; only `.complete` leaves a record of it on the server (Meerkat's reminder timeline).
enum CompletionAction: Sendable {
    case complete, skip
}

extension EditableResource {
    static func newDraft(in _: Parent, today: Date) -> Draft { newDraft(today: today) }
    static func normalized(_ draft: Draft) -> Draft { draft }
    static var imageSlot: ImageSlot<Value>? { nil }
}

extension CalendarDay {
    /// The day at midnight UTC, the way Meerkat's web UI sends a picked day.
    var wireMidnight: String { String(format: "%04d-%02d-%02dT00:00:00Z", year, month, day) }
}

enum Locator: Sendable {
    /// The record's own endpoint, such as `notes/7`.
    case record(String)
    /// A record with no GET of its own, such as a relationship: PUT and DELETE go to the path, and
    /// a fetch reads the list and takes the row with the record's key. No row there is a 404.
    case listed(String, in: List)

    struct List: Sendable {
        let path: String
        let itemsKey: String
        let paged: Bool
        var query: [URLQueryItem] = []
    }
}

enum RecordChange<Value: Hashable & Sendable>: Hashable, Sendable {
    /// Created or updated.
    case saved(Value)
    /// The opened value, so the patch knows where it lived.
    case deleted(Value)
}

/// A record as the server sent it on a GET, PUT or POST reply. Only this file can make one, so
/// every update and delete starts from the server, never from the snapshot (ADR-0004, ADR-0011).
struct ServerCopy<R: EditableResource>: Equatable, Sendable {
    let value: R.Value
    var key: R.Key { R.key(of: value) }
    fileprivate let record: JSONObject

    fileprivate init?(_ record: JSONObject) {
        guard let value = R.parse(record) else { return nil }
        self.value = value
        self.record = record
    }

    func hasKey(_ key: String) -> Bool { record[key] != nil }

    /// What "differs" means for the conflict check: any key outside `R.expansionKeys` added,
    /// removed or changed. `UpdatedAt` counts on purpose: any write since the screen opened is a
    /// conflict, even one to a field the app doesn't show.
    fileprivate var comparable: JSONObject { record.filter { !R.expansionKeys.contains($0.key) } }

    /// The conflict check. The draft half catches what only an expansion shows, such as an
    /// activity's participants, and it ignores the rest of the expansion, such as their names.
    fileprivate func differs(from base: ServerCopy) -> Bool {
        comparable != base.comparable || R.draft(of: value) != R.draft(of: base.value)
    }

    /// True when this copy is `base` with `sent` applied, ignoring `UpdatedAt`: an earlier attempt
    /// landed, or someone made the identical change. Judged on drafts, because a write key need
    /// not be a record key (an activity's `contact_ids` comes back as `contacts`).
    fileprivate func holds(_ sent: R.Draft, writing keys: some Sequence<String>, over base: ServerCopy) -> Bool {
        let ignored = R.expansionKeys.union(["UpdatedAt"]).union(keys)
        let others = Set(record.keys).union(base.record.keys).subtracting(ignored)
        return R.draft(of: value) == sent && others.allSatisfy { record[$0] == base.record[$0] }
    }
}

/// The only body `send` accepts. Anyone can read it; only this file can make one.
struct WriteBody: Sendable {
    let data: Data
    let contentType: String

    fileprivate init(_ object: JSONObject) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // JSONEncoder throws only for a non-finite number, and JSONValue encodes those as null.
        data = try! encoder.encode(object)
        contentType = "application/json"
    }

    /// A `multipart/form-data` body with one JPEG file part, as a browser sends a file input.
    fileprivate init(jpeg: PhotoJPEG, field: String) {
        let boundary = "MoorCat-\(UUID().uuidString)"
        var data = Data("--\(boundary)\r\n".utf8)
        data += Data("Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(field).jpg\"\r\n".utf8)
        data += Data("Content-Type: image/jpeg\r\n\r\n".utf8)
        data += jpeg.data
        data += Data("\r\n--\(boundary)--\r\n".utf8)
        self.data = data
        contentType = "multipart/form-data; boundary=\(boundary)"
    }
}

/// What a failed send means, whatever the write: the cases `WriteFailure` shares, and all a write
/// can end in that reads nothing first, such as a photo upload.
enum SendFailure: Error, Equatable {
    /// 404: the record, or the contact it belongs to, is gone. Nothing was written.
    case gone
    /// Meerkat refused the body. Trying again won't help.
    case rejected(message: String)
    /// Nothing was written. Trying again resends.
    case notSaved(MeerkatError)
    /// The write may have landed.
    case outcomeUnknown(MeerkatError)

    init(_ error: MeerkatError) {
        switch error {
        case .notFound: self = .gone
        case .server(code: "VALIDATION_ERROR", let message), .server(code: "INVALID_INPUT", let message),
             .server(code: "MISSING_FIELD", let message):
            self = .rejected(message: message)
        case let error where error.mayHaveReachedServer: self = .outcomeUnknown(error)
        default: self = .notSaved(error)
        }
    }

    /// For a write that is a plain resend: true when nothing was written or the outcome is unknown.
    var canResend: Bool {
        switch self {
        case .gone, .rejected: false
        case .notSaved, .outcomeUnknown: true
        }
    }
}

/// Each case is one thing the editor tells the user, with its own button.
enum WriteFailure<R: EditableResource>: Error, Equatable {
    /// The second GET differs from the opened copy; this is the server's copy. Nothing was written.
    case changedOnServer(ServerCopy<R>)
    /// The record is gone (404 on the second GET or on the PUT). Nothing was written.
    case gone
    /// Meerkat refused the body. Trying again won't help.
    case rejected(message: String)
    /// Nothing was written: the request never reached Meerkat, Meerkat refused it before the
    /// handler, or the list check found no new record. Trying again resends.
    case notSaved(MeerkatError)
    /// The write may have landed and the check couldn't tell. Trying again checks before it resends.
    case outcomeUnknown(MeerkatError)

    init(_ failure: SendFailure) {
        switch failure {
        case .gone: self = .gone
        case .rejected(let message): self = .rejected(message: message)
        case .notSaved(let error): self = .notSaved(error)
        case .outcomeUnknown(let error): self = .outcomeUnknown(error)
        }
    }
}

extension MeerkatError {
    /// False only when the server certainly did not run the write.
    var mayHaveReachedServer: Bool {
        switch self {
        case .unreachable(let code): !Self.neverSent.contains(code)
        // Meerkat answered with its envelope. Its creates are one insert, so an error reply means no row.
        case .tokenRejected, .notFound, .rateLimited, .server, .serverTooOld: false
        // A proxy's 502 or 504 can come after it forwarded the request.
        case .notMeerkat: true
        // A 2xx whose body couldn't be read: the write very likely landed.
        case .unexpectedResponse: true
        }
    }

    /// Failures before a request byte reached the server.
    private static let neverSent: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed,
        .cannotConnectToHost, .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
        .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection, .badURL, .unsupportedURL,
    ]
}

extension MeerkatClient {
    /// `POST /contacts/:id/profile_picture`, and the name Meerkat gave the new picture.
    ///
    /// Not an `EditableResource`, and no ADR-0011 check first: there is no draft and no JSON body,
    /// so no field the upload could clear or an edit it could lose. Meerkat replaces the picture
    /// whole, so sending the same upload again leaves the same picture: Try Again after any
    /// failure, `.outcomeUnknown` too, is a plain resend.
    func uploadPhoto(_ upload: PhotoUpload, of id: ContactID) async throws(SendFailure) -> PhotoRef {
        let path = "contacts/\(id.rawValue)/profile_picture"
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "POST", query: [], accept: "application/json",
                                           body: WriteBody(jpeg: upload.photo, field: "photo"))
            // The bare contact. Its `photo` is a new name on every upload.
            guard let reply = try? JSONDecoder().decode(JSONObject.self, from: data),
                  let ref = PhotoRef(meerkat: reply["photo"])
            else { throw .unexpectedResponse(context: "\(path).photo") }
            return ref
        } catch {
            throw SendFailure(error)
        }
    }

    /// `DELETE /contacts/:id/profile_picture`. Only Meerkat 2.0 has it. A contact with no photo also
    /// answers 200, so Try Again after any failure is a plain resend. A 404 is a deleted contact.
    func removePhoto(of id: ContactID) async throws(SendFailure) {
        let path = "contacts/\(id.rawValue)/profile_picture"
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "DELETE", query: [], accept: "application/json")
            // The bare contact.
            guard let reply = try? JSONDecoder().decode(JSONObject.self, from: data), reply["photo"] == .string("")
            else { throw .unexpectedResponse(context: "\(path).photo") }
        } catch {
            throw SendFailure(error)
        }
    }

    /// `POST /notes/:id/image` or `/activities/:id/image`, and the name Meerkat gave the new image.
    /// Only Meerkat 2.0 has them.
    ///
    /// No ADR-0011 check first, and Try Again after any failure is a plain resend, for the reasons
    /// that `uploadPhoto` gives.
    func uploadImage(_ jpeg: PhotoJPEG, of item: ImagedItem) async throws(SendFailure) -> PhotoRef {
        let path = item.imagePath
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "POST", query: [], accept: "application/json",
                                           body: WriteBody(jpeg: jpeg, field: "image"))
            guard let reply = try? JSONDecoder().decode(JSONObject.self, from: data),
                  let ref = PhotoRef(meerkat: reply["image"])
            else { throw .unexpectedResponse(context: "\(path).image") }
            return ref
        } catch {
            throw SendFailure(error)
        }
    }

    /// `DELETE /notes/:id/image` or `/activities/:id/image`. A 404 is success, for a deleted item too:
    /// gone is the goal. No body, so Try Again after any failure is a plain resend.
    func removeImage(of item: ImagedItem) async throws(SendFailure) {
        do throws(MeerkatError) {
            _ = try await send(item.imagePath, method: "DELETE", query: [], accept: "application/json")
        } catch .notFound {
            return
        } catch {
            throw SendFailure(error)
        }
    }

    /// `POST /contacts/:id/archive` or `/unarchive`. Archiving also deletes the contact's
    /// reminders, in the same transaction; unarchiving brings none back.
    ///
    /// Not an `EditableResource`, and no fresh GET first: ADR-0004 governs writes that send a body
    /// built from a record. These send none, so there is no field to clobber, and each sets the
    /// flag whatever it was: Try Again after any failure, `.outcomeUnknown` too, is a plain resend.
    func setArchived(_ archived: Bool, of id: ContactID) async throws(SendFailure) {
        let path = "contacts/\(id.rawValue)/\(archived ? "archive" : "unarchive")"
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "POST", query: [], accept: "application/json")
            // The bare contact.
            guard let reply = try? JSONDecoder().decode(JSONObject.self, from: data),
                  reply["archived"] == .bool(archived)
            else { throw .unexpectedResponse(context: "\(path).archived") }
        } catch {
            throw SendFailure(error)
        }
    }

    /// `POST /contacts/bulk-update`: one change to many contacts, all or nothing. Only Meerkat 2.0 has it.
    ///
    /// Not an `EditableResource`, and no fresh GET first (ADR-0028): the body holds only the change, and
    /// Meerkat applies it to what it holds then. Each part sets a state: a circle is there or not, a text
    /// has the value or the contact's own, a city goes into the first address, the archived flag is on or
    /// off. Meerkat then writes no contact that already is so, and makes no second job. So Try Again after
    /// any failure, `.outcomeUnknown` too, is a plain resend. A contact in the trash is skipped; `.gone`
    /// means that one is on the server no more, and that none changed.
    func bulkUpdate(_ edit: BulkEdit) async throws(SendFailure) -> BulkEditResult {
        let path = "contacts/bulk-update"
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "POST", query: [], accept: "application/json",
                                           body: WriteBody(edit.wire))
            guard let reply = try? JSONDecoder().decode(JSONObject.self, from: data),
                  case .integer(let updated)? = reply["updated"], case .integer(let kept)? = reply["kept"]
            else { throw .unexpectedResponse(context: path) }
            return BulkEditResult(updated: Int(updated), kept: Int(kept))
        } catch {
            throw SendFailure(error)
        }
    }

    /// `DELETE /reminders/:id`, for a caller that wants the reminder gone whatever it says now. A 404 is
    /// success: gone is the goal. No body, so Try Again after any failure is a plain resend.
    func deleteReminder(_ id: UInt) async throws(SendFailure) {
        do throws(MeerkatError) {
            _ = try await send("reminders/\(id)", method: "DELETE", query: [], accept: "application/json")
        } catch .notFound {
            return
        } catch {
            throw SendFailure(error)
        }
    }

    /// `DELETE /reminder-completions/:id`. A 404 is success: gone is the goal.
    ///
    /// Not an `EditableResource`, and no fresh GET first: ADR-0004 governs writes that send a body
    /// built from a record. This sends none, and Meerkat has no write that changes a completion, so
    /// there is no edit it could lose. Try Again after any failure, `.outcomeUnknown` too, is a
    /// plain resend.
    func deleteReminderCompletion(_ id: UInt) async throws(SendFailure) {
        do throws(MeerkatError) {
            _ = try await send("reminder-completions/\(id)", method: "DELETE", query: [], accept: "application/json")
        } catch .notFound {
            return
        } catch {
            throw SendFailure(error)
        }
    }

    /// `POST /trash/contacts/:id/restore`. The reply holds no contact, so only a refresh shows it.
    ///
    /// Not an `EditableResource`, and no fresh GET first: it sends no body, so there is no field to
    /// clobber. A 404 has two meanings: an earlier attempt landed and its reply was lost, or the
    /// contact was deleted for good. A GET of the contact tells them apart, so Try Again after any
    /// failure is a plain resend.
    func restoreContact(_ id: ContactID) async throws(SendFailure) {
        do throws(MeerkatError) {
            _ = try await send("trash/contacts/\(id.rawValue)/restore", method: "POST", query: [], accept: "application/json")
            return
        } catch .notFound {
        } catch {
            throw SendFailure(error)
        }
        do throws(MeerkatError) {
            _ = try await fetch(ContactResource.self, id)
        } catch .notFound {
            throw .gone
        } catch {
            throw .outcomeUnknown(error)
        }
    }

    /// `DELETE /trash/contacts/:id`, which deletes the contact for good. A 404 is success: gone is the
    /// goal. No body, so Try Again after any failure is a plain resend, as for `emptyTrash()`.
    func purgeContact(_ id: ContactID) async throws(SendFailure) {
        do throws(MeerkatError) {
            _ = try await send("trash/contacts/\(id.rawValue)", method: "DELETE", query: [], accept: "application/json")
        } catch .notFound {
            return
        } catch {
            throw SendFailure(error)
        }
    }

    /// `DELETE /trash/contacts`, which deletes every contact in the trash for good. After an error
    /// Meerkat can have deleted some of them.
    func emptyTrash() async throws(SendFailure) {
        do throws(MeerkatError) {
            _ = try await send("trash/contacts", method: "DELETE", query: [], accept: "application/json")
        } catch {
            throw SendFailure(error)
        }
    }

    /// One change to the account's field settings, and the setting as the server now holds it
    /// (ADR-0021).
    ///
    /// Not an `EditableResource`: the change is applied to the stored value that this GET reads, not
    /// to the copy on the screen, so there is no draft to compare. A change that the server already
    /// holds sends no write, so Try Again after any failure, `.outcomeUnknown` too, is a plain resend.
    func changeFieldSettings(_ change: FieldSettingsChange) async throws(SendFailure) -> FieldSettingValue {
        let value: FieldSettingValue, isHeld: Bool
        do throws(MeerkatError) {
            if case .birthdayFilter(let filter) = change {
                value = .birthdayFilter(filter)
                isHeld = try await birthdayFilter() == filter
            } else {
                let stored = try await storedFieldSettings()
                value = change.applied(to: stored)
                isHeld = stored.holds(value)
            }
        } catch {
            throw .notSaved(error)
        }
        if isHeld { return value }
        let (method, path, body, held) = value.wire
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: method, query: [], accept: "application/json",
                                           body: body.map(WriteBody.init))
            let reply = (try? JSONDecoder().decode(JSONObject.self, from: data)) ?? [:]
            if let wrong = held.keys.sorted().first(where: { reply[$0] != held[$0] }) {
                throw .unexpectedResponse(context: "\(path).\(wrong)")
            }
            return value
        } catch {
            throw SendFailure(error)
        }
    }

    /// ADR-0011 step 1. 404 is `.notFound`.
    func fetch<R: EditableResource>(_: R.Type, _ key: R.Key) async throws(MeerkatError) -> ServerCopy<R> {
        switch R.locate(key) {
        case .record(let path):
            guard let copy = ServerCopy<R>(try await get(path, query: [], as: JSONObject.self)) else {
                throw .unexpectedResponse(context: path)
            }
            return copy
        case .listed(_, let list):
            guard let copy = try await first(R.self, in: list, where: { $0.key == key }) else { throw .notFound }
            return copy
        }
    }

    /// ADR-0011 steps 2 and 3, and safe to call again after any failure.
    func update<R: EditableResource>(_ base: ServerCopy<R>, to draft: R.Draft)
        async throws(WriteFailure<R>) -> ServerCopy<R> {
        let draft = R.normalized(draft)
        let edits = R.edits(draft, from: R.draft(of: base.value))
        if edits.isEmpty { return base }
        let latest = try await latestCopy(of: base)
        if latest.differs(from: base) {
            if latest.holds(draft, writing: edits.keys, over: base) { return latest }
            throw .changedOnServer(latest)
        }
        let path = Self.path(of: R.locate(base.key))
        let body = WriteBody(base.comparable.merging(edits) { $1 })
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "PUT", query: [], accept: "application/json", body: body)
            if let copy = ServerCopy<R>(reply: data) { return copy }
            if let copy = try? await fetch(R.self, base.key) { return copy }
            throw .unexpectedResponse(context: path)
        } catch .notFound {
            throw .gone
        } catch {
            throw Self.failure(error)
        }
    }

    /// POST, then after an ambiguous failure the list check (ADR-0011, "after a failed POST").
    /// `knownKeys` are the parent's records the app already knew; a match outside them is ours.
    func create<R: EditableResource>(_: R.Type, _ draft: R.Draft, in parent: R.Parent, knownKeys: Set<R.Key>)
        async throws(WriteFailure<R>) -> ServerCopy<R> {
        let draft = R.normalized(draft)
        let path = R.createPath(in: parent)
        let failure: MeerkatError
        do throws(MeerkatError) {
            let (data, _) = try await send(path, method: "POST", query: [], accept: "application/json",
                                           body: WriteBody(R.newRecord(draft, in: parent)))
            if let copy = ServerCopy<R>(reply: data) { return copy }
            failure = .unexpectedResponse(context: path)
        } catch {
            failure = error
        }
        guard failure.mayHaveReachedServer else { throw Self.failure(failure) }
        do throws(MeerkatError) {
            if let found = try await created(R.self, draft, in: parent, knownKeys: knownKeys) { return found }
        } catch {
            throw .outcomeUnknown(failure)
        }
        throw .notSaved(failure)
    }

    /// The same check as `update`, then DELETE. A 404 at either step is success: gone is the goal.
    func delete<R: EditableResource>(_ base: ServerCopy<R>) async throws(WriteFailure<R>) {
        let latest: ServerCopy<R>
        do throws(WriteFailure<R>) {
            latest = try await latestCopy(of: base)
        } catch .gone {
            return
        }
        if latest.differs(from: base) { throw .changedOnServer(latest) }
        do throws(MeerkatError) {
            _ = try await send(Self.path(of: R.locate(base.key)), method: "DELETE", query: [],
                               accept: "application/json")
        } catch .notFound {
            return
        } catch {
            throw Self.failure(error)
        }
    }

    /// Completes the record the user saw, never one that changed under them.
    ///
    /// The check compares user fields (`R.draft(of:)`), not the whole record: completion writes no
    /// field, so it cannot clobber one the app doesn't know, and the mail scheduler's writes on the
    /// due day must not block it. A moved day does block it: that is someone else's completion, and
    /// a second one would skip a period.
    ///
    /// `seen` is the snapshot's value, not a `ServerCopy`: complete sends no body, and the first GET
    /// here is the fresh read ADR-0004 asks for. `mayHaveLanded` is for Try Again after
    /// `.outcomeUnknown`: a 404 or a moved day then means the earlier POST landed. A skip lands the
    /// same way, so all of this holds for it too.
    func complete<R: CompletableResource>(_: R.Type, _ seen: R.Value, as action: CompletionAction = .complete,
                                          mayHaveLanded: Bool) async throws(WriteFailure<R>) -> RecordChange<R.Value> {
        let key = R.key(of: seen)
        let latest: ServerCopy<R>
        do throws(MeerkatError) {
            latest = try await fetch(R.self, key)
        } catch .notFound {
            if mayHaveLanded { return .deleted(seen) }
            throw .gone
        } catch {
            throw .notSaved(error)
        }
        if R.draft(of: latest.value) != R.draft(of: seen) {
            if mayHaveLanded && R.isCompletion(of: seen, latest.value) { return .saved(latest.value) }
            throw .changedOnServer(latest)
        }
        let path = R.completePath(key)
        do throws(MeerkatError) {
            let query = action == .skip ? [URLQueryItem(name: "skip", value: "true")] : []
            let (data, _) = try await send(path, method: "POST", query: query, accept: "application/json")
            if let copy = ServerCopy<R>(reply: data) { return .saved(copy.value) }
            if R.vanishesOnCompletion(seen) { return .deleted(seen) }
            do throws(MeerkatError) {
                return .saved(try await fetch(R.self, key).value)
            } catch .notFound {
                return .deleted(seen)
            } catch {
                throw .unexpectedResponse(context: path)
            }
        } catch .notFound {
            throw .gone
        } catch {
            throw Self.failure(error)
        }
    }

    private func latestCopy<R: EditableResource>(of base: ServerCopy<R>) async throws(WriteFailure<R>) -> ServerCopy<R> {
        do throws(MeerkatError) {
            return try await fetch(R.self, base.key)
        } catch .notFound {
            throw .gone
        } catch {
            throw .notSaved(error)
        }
    }

    /// The first record in `parent`'s list that the app didn't know and that holds `draft`.
    /// For Try Again after a create's `.outcomeUnknown`: the record an earlier POST of `draft`
    /// made, or nil when the list holds none. Nil is certain; a failed list read is `.outcomeUnknown`.
    func findCreated<R: EditableResource>(_: R.Type, _ draft: R.Draft, in parent: R.Parent, knownKeys: Set<R.Key>)
        async throws(WriteFailure<R>) -> ServerCopy<R>? {
        do throws(MeerkatError) {
            return try await created(R.self, R.normalized(draft), in: parent, knownKeys: knownKeys)
        } catch {
            throw .outcomeUnknown(error)
        }
    }

    /// Every record of `list` that parses, page by page: a fresh read to pick a record to write
    /// from, such as a contact's birthday reminder (ADR-0004).
    func copies<R: EditableResource>(_: R.Type, in list: Locator.List) async throws(MeerkatError) -> [ServerCopy<R>] {
        var copies: [ServerCopy<R>] = []
        _ = try await first(R.self, in: list) { copy in
            copies.append(copy)
            return false
        }
        return copies
    }

    private func created<R: EditableResource>(_: R.Type, _ draft: R.Draft, in parent: R.Parent, knownKeys: Set<R.Key>)
        async throws(MeerkatError) -> ServerCopy<R>? {
        try await first(R.self, in: R.list(for: draft, in: parent)) { copy in
            !knownKeys.contains(copy.key) && R.draft(of: copy.value) == draft
        }
    }

    /// The first record of `list`, page by page, that `match` accepts. A record that doesn't parse
    /// is skipped.
    private func first<R: EditableResource>(_: R.Type, in list: Locator.List, where match: (ServerCopy<R>) -> Bool)
        async throws(MeerkatError) -> ServerCopy<R>? {
        var page = 1
        var seen = 0
        while true {
            let query = list.query + (list.paged
                ? [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "limit", value: "100")]
                : [])
            let reply = try await get(list.path, query: query, as: JSONObject.self)
            let items: [JSONValue]
            switch reply[list.itemsKey] ?? .null {
            case .array(let array): items = array
            case .null: items = []
            default: throw .unexpectedResponse(context: "\(list.path).\(list.itemsKey)")
            }
            for case .object(let record) in items {
                if let copy = ServerCopy<R>(record), match(copy) { return copy }
            }
            seen += items.count
            guard list.paged, !items.isEmpty, case .integer(let total)? = reply["total"], seen < total else {
                return nil
            }
            page += 1
        }
    }

    private static func path(of locator: Locator) -> String {
        switch locator {
        case .record(let path), .listed(let path, _): path
        }
    }

    private static func failure<R>(_ error: MeerkatError) -> WriteFailure<R> { WriteFailure(SendFailure(error)) }
}

private extension BulkEdit {
    /// No key for what does not change. `only_empty` goes only with a text.
    var wire: JSONObject {
        func list(_ names: [String]) -> JSONValue { .array(names.map(JSONValue.string)) }
        var body: JSONObject = ["contact_ids": .array(contacts.map { .integer(Int64($0.rawValue)) })]
        if !addedCircles.isEmpty { body["add_circles"] = list(addedCircles) }
        if !removedCircles.isEmpty { body["remove_circles"] = list(removedCircles) }
        for (field, value) in text { body[field.rawValue] = .string(value) }
        if !text.isEmpty && !replacesValues { body["only_empty"] = .bool(true) }
        if let archived { body["archived"] = .bool(archived) }
        return body
    }
}

private extension FieldSettingValue {
    /// The request, and what its reply must hold.
    var wire: (method: String, path: String, body: JSONObject?, held: JSONObject) {
        func patch(_ path: String, _ key: String, _ json: JSONValue, replyKey: String)
            -> (String, String, JSONObject?, JSONObject) { ("PATCH", path, [key: json], [replyKey: json]) }
        func list(_ items: [String]) -> JSONValue { .array(items.map(JSONValue.string)) }
        switch self {
        case .enabled(let keys):
            return patch("users/enabled-contact-fields", "fields", list(keys), replyKey: "enabled_contact_fields")
        case .customFieldNames(let names):
            return patch("users/custom-fields", "names", list(names), replyKey: "custom_field_names")
        case .hidesEmpty(let hidesEmpty):
            return patch("users/contact-field-display", "hide_empty_contact_fields", .bool(hidesEmpty),
                         replyKey: "hide_empty_contact_fields")
        case .hiddenTabs(let keys):
            return patch("users/hidden-contact-tabs", "tabs", list(keys), replyKey: "hidden_contact_tabs")
        case .selfContact(let contact?):
            let id = JSONValue.integer(Int64(contact.rawValue))
            return ("PUT", "users/self-contact", ["contact_id": id], ["self_contact_id": id])
        case .selfContact(nil):
            return ("DELETE", "users/self-contact", nil, ["self_contact_id": .null])
        case .birthdayFilter(let filter):
            // The reply is the stored filter. The names are already as Meerkat stores them.
            let json: JSONObject = ["mode": .string(filter.meerkatMode), "circles": list(filter.circles)]
            return ("PATCH", "users/birthday-circle-filter", json, json)
        }
    }
}

private extension ServerCopy {
    /// From a PUT or POST reply, `{"message", "<replyKey>": {...}}` or the bare record. An envelope
    /// has no top-level `ID`, so it never parses as a record.
    init?(reply data: Data) {
        guard let reply = try? JSONDecoder().decode(JSONObject.self, from: data) else { return nil }
        if case .object(let record)? = reply[R.replyKey] {
            self.init(record)
        } else {
            self.init(reply)
        }
    }
}
