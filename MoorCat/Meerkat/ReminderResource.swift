import Foundation

/// `Reminder` has no contact id, and the snapshot places a reminder by its contact.
struct OwnedReminder: Hashable, Sendable {
    let reminder: Reminder
    let contact: ContactID
}

/// Every field a user sets in Meerkat.
struct ReminderDraft: Equatable, Sendable {
    var message: String
    /// The UTC day Meerkat stores (`remind_at` at midnight UTC).
    var day: CalendarDay
    /// `.other` only when the opened reminder had it; an untouched value is never sent.
    var recurrence: Recurrence
    var byMail: Bool
    /// Meerkat's `reoccur_from_completion`. Kept while recurrence is `.once`, as the web UI keeps
    /// it, so switching back to a repeat restores the user's choice.
    var countsFromCompletion: Bool
}

enum ReminderResource: CompletableResource {
    static let maxLength = 500
    static let replyKey = "reminder"
    static let expansionKeys: Set<String> = ["contact"]

    static func locate(_ id: UInt) -> Locator { .record("reminders/\(id)") }

    static func key(of value: OwnedReminder) -> UInt { value.reminder.id }

    static func createPath(in contact: ContactID) -> String { "contacts/\(contact.rawValue)/reminders" }

    static func list(for _: ReminderDraft, in contact: ContactID) -> Locator.List {
        Locator.List(path: "contacts/\(contact.rawValue)/reminders", itemsKey: "reminders", paged: false)
    }

    static func knownKeys(in contact: ContactID, of snapshot: Snapshot) -> Set<UInt> {
        Set(snapshot.directory.page(for: contact)?.person.details.reminders.reminders.map(\.id) ?? [])
    }

    /// The snapshot's rule for a null flag (false), so a patched snapshot equals the next download.
    static func parse(_ record: JSONObject) -> OwnedReminder? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .string(let message)? = record["message"],
              case .string(let rawDate)? = record["remind_at"], let remindAt = WireTime.parse(rawDate),
              case .string(let recurrence)? = record["recurrence"],
              case .integer(let owner)? = record["contact_id"], owner > 0
        else { return nil }
        let reminder = Reminder(id: UInt(id), message: message, remindAt: remindAt,
                                recurrence: Recurrence(meerkat: recurrence), byMail: record["by_mail"] == .bool(true),
                                reoccursFromCompletion: record["reoccur_from_completion"] == .bool(true))
        return OwnedReminder(reminder: reminder, contact: ContactID(rawValue: UInt(owner)))
    }

    static func draft(of value: OwnedReminder) -> ReminderDraft {
        let reminder = value.reminder
        return ReminderDraft(message: reminder.message, day: reminder.day, recurrence: reminder.recurrence,
                             byMail: reminder.byMail, countsFromCompletion: reminder.reoccursFromCompletion)
    }

    /// Meerkat's web UI defaults. Its date jump to one period ahead when a new reminder's
    /// recurrence changes is left out: a date that moves by itself beside a visible picker surprises.
    static func newDraft(today: Date) -> ReminderDraft {
        ReminderDraft(message: "", day: CalendarDay(today, in: .current), recurrence: .once, byMail: true,
                      countsFromCompletion: true)
    }

    /// Flags go as JSON booleans, false included: a pointer to false is not a zero value to GORM's
    /// `Updates`, so turning a flag off persists (measured on 1.7.0). An untouched day is left out,
    /// so the server's own `remind_at` string goes back unchanged.
    static func edits(_ draft: ReminderDraft, from base: ReminderDraft) -> JSONObject {
        var edits: JSONObject = [:]
        if draft.message != base.message { edits["message"] = .string(draft.message) }
        if draft.day != base.day { edits["remind_at"] = .string(draft.day.wireMidnight) }
        if draft.recurrence != base.recurrence { edits["recurrence"] = .string(draft.recurrence.meerkatValue) }
        if draft.byMail != base.byMail { edits["by_mail"] = .bool(draft.byMail) }
        if draft.countsFromCompletion != base.countsFromCompletion {
            edits["reoccur_from_completion"] = .bool(draft.countsFromCompletion)
        }
        return edits
    }

    /// Meerkat validates a new reminder as a whole record, `contact_id` included.
    static func newRecord(_ draft: ReminderDraft, in contact: ContactID) -> JSONObject {
        [
            "message": .string(draft.message), "remind_at": .string(draft.day.wireMidnight),
            "recurrence": .string(draft.recurrence.meerkatValue), "by_mail": .bool(draft.byMail),
            "reoccur_from_completion": .bool(draft.countsFromCompletion),
            "contact_id": .integer(Int64(contact.rawValue)),
        ]
    }

    static func problems(_ draft: ReminderDraft) -> [String] {
        if draft.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return ["Write a message first."] }
        // Meerkat's validator counts runes, which are Unicode scalars.
        if draft.message.unicodeScalars.count > maxLength {
            return ["A reminder can hold up to \(maxLength.formatted()) characters."]
        }
        return []
    }

    /// Nil, so a refresh decides, when the snapshot holds the id on another contact: removing it
    /// there and adding it here is the refresh's job.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<OwnedReminder>) -> Snapshot? {
        let directory: Directory?
        switch change {
        case .saved(let value):
            if let held = seen(value.reminder.id, in: snapshot), held.contact != value.contact { return nil }
            directory = snapshot.directory.updatingDetails(of: value.contact) {
                $0.reminders = $0.reminders.upserting(value.reminder)
            }
        case .deleted(let value):
            directory = snapshot.directory.updatingDetails(of: value.contact) {
                $0.reminders = $0.reminders.removing(value.reminder.id)
            }
        }
        return directory.map { snapshot.replacing(directory: $0) }
    }

    static func completePath(_ id: UInt) -> String { "reminders/\(id)/complete" }

    static func seen(_ id: UInt, in snapshot: Snapshot) -> OwnedReminder? {
        for person in snapshot.directory.people {
            if let reminder = person.details.reminders.reminders.first(where: { $0.id == id }) {
                return OwnedReminder(reminder: reminder, contact: person.id)
            }
        }
        return nil
    }

    static func vanishesOnCompletion(_ seen: OwnedReminder) -> Bool { seen.reminder.recurrence == .once }

    static func isCompletion(of seen: OwnedReminder, _ latest: OwnedReminder) -> Bool {
        var before = draft(of: seen)
        let after = draft(of: latest)
        guard before.day != after.day, seen.contact == latest.contact else { return false }
        before.day = after.day
        return before == after
    }
}

extension MeerkatClient {
    /// The contact's reminders, read fresh. 404 is `.notFound`, for a contact that is gone.
    func reminders(of contact: ContactID) async throws(MeerkatError) -> [ServerCopy<ReminderResource>] {
        try await copies(ReminderResource.self,
                         in: ReminderResource.list(for: ReminderResource.newDraft(today: .now), in: contact))
    }
}
