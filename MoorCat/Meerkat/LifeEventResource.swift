import Foundation

/// A life event's id with its contact, whose list is the event's only GET.
struct LifeEventKey: Hashable, Sendable {
    let contact: ContactID
    let id: UInt
}

/// `LifeEvent` has no contact id, and the snapshot places an event by its contact.
struct ContactLifeEvent: Hashable, Sendable {
    let contact: ContactID
    let event: LifeEvent
}

/// Every field a user sets on a Meerkat life event.
struct LifeEventDraft: Equatable, Sendable {
    var type: String
    /// Nil only when the opened event's date is no real day: `edits` then sends no date unless the
    /// user picks one.
    var date: PartialDate?
    var note: String
}

/// Only Meerkat 2.0 has life events. Its records have no `UpdatedAt`, so the conflict check compares
/// the fields alone.
enum LifeEventResource: EditableResource {
    /// Meerkat's validator limits, counted in runes (Unicode scalars).
    static let typeLimit = 50
    static let noteLimit = 1000

    /// Meerkat's web UI choices for `type`, in its order. Any other text is allowed too.
    static let presets = [
        "Anniversary", "First met", "Engagement", "Wedding", "Child born", "Graduation", "New job", "Moved",
        "Retirement", "Divorce",
    ]

    static let replyKey = "life_event"
    static let expansionKeys: Set<String> = []

    static func locate(_ key: LifeEventKey) -> Locator {
        .listed("contacts/\(key.contact.rawValue)/life-events/\(key.id)", in: contactsList(key.contact))
    }

    static func key(of value: ContactLifeEvent) -> LifeEventKey {
        LifeEventKey(contact: value.contact, id: value.event.id)
    }

    static func createPath(in contact: ContactID) -> String { "contacts/\(contact.rawValue)/life-events" }

    static func list(for _: LifeEventDraft, in contact: ContactID) -> Locator.List { contactsList(contact) }

    static func knownKeys(in contact: ContactID, of snapshot: Snapshot) -> Set<LifeEventKey> {
        Set(snapshot.directory.person(contact)?.details.lifeEvents.events
            .map { LifeEventKey(contact: contact, id: $0.id) } ?? [])
    }

    static func parse(_ record: JSONObject) -> ContactLifeEvent? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .integer(let contact)? = record["contact_id"], contact > 0,
              case .string(let type)? = record["type"],
              case .string(let date)? = record["date"],
              case .string(let note)? = record["note"]
        else { return nil }
        return ContactLifeEvent(contact: ContactID(rawValue: UInt(contact)),
                                event: LifeEvent(id: UInt(id), type: type, date: PartialDate(meerkat: date), note: note))
    }

    static func draft(of value: ContactLifeEvent) -> LifeEventDraft {
        LifeEventDraft(type: value.event.type, date: value.event.date, note: value.event.note)
    }

    static func newDraft(today: Date) -> LifeEventDraft {
        LifeEventDraft(type: "", date: PartialDate(CalendarDay(today, in: .current), yearKnown: true), note: "")
    }

    /// Meerkat trims the type before it stores it.
    static func normalized(_ draft: LifeEventDraft) -> LifeEventDraft {
        var draft = draft
        draft.type = draft.type.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft
    }

    static func edits(_ draft: LifeEventDraft, from base: LifeEventDraft) -> JSONObject {
        let old = wire(base)
        return wire(draft).filter { old[$0.key] != $0.value }
    }

    static func newRecord(_ draft: LifeEventDraft, in _: ContactID) -> JSONObject { wire(draft) }

    static func problems(_ draft: LifeEventDraft) -> [String] {
        let type = normalized(draft).type
        var problems: [String] = []
        if type.isEmpty { problems.append("Give the life event a type.") }
        if type.unicodeScalars.count > typeLimit {
            problems.append("A type can hold up to \(typeLimit.formatted()) characters.")
        }
        if draft.note.unicodeScalars.count > noteLimit {
            problems.append("A note can hold up to \(noteLimit.formatted()) characters.")
        }
        return problems
    }

    /// Nil only when the contact isn't in the snapshot: placing the event is then the refresh's job.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<ContactLifeEvent>) -> Snapshot? {
        let directory = switch change {
        case .saved(let value):
            snapshot.directory.updatingDetails(of: value.contact) { $0.lifeEvents = $0.lifeEvents.upserting(value.event) }
        case .deleted(let value):
            snapshot.directory.updatingDetails(of: value.contact) { $0.lifeEvents = $0.lifeEvents.removing(value.event.id) }
        }
        return directory.map { snapshot.replacing(directory: $0) }
    }

    private static func contactsList(_ contact: ContactID) -> Locator.List {
        Locator.List(path: "contacts/\(contact.rawValue)/life-events", itemsKey: "life_events", paged: false)
    }

    private static func wire(_ draft: LifeEventDraft) -> JSONObject {
        var wire: JSONObject = ["type": .string(draft.type), "note": .string(draft.note)]
        if let date = draft.date { wire["date"] = .string(date.meerkatString) }
        return wire
    }
}
