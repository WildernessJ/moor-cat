import Foundation

/// Every field a user sets on a Meerkat activity.
struct ActivityDraft: Equatable, Sendable {
    var title: String
    /// The UTC day, as for notes: Meerkat's web UI stores a picked day at midnight UTC.
    var day: CalendarDay
    var location: String
    var description: String
    var participants: Set<ContactID>
}

enum ActivityResource: EditableResource {
    /// Meerkat's validator limits, counted in runes (Unicode scalars). The same from 1.5.0 to 1.8.0.
    static let titleLimit = 200
    static let locationLimit = 300
    static let descriptionLimit = 2000

    static let replyKey = "activity"
    /// The participants as contact records, whose names and photos change with the contact.
    static let expansionKeys: Set<String> = ["contacts"]

    static func locate(_ id: UInt) -> Locator { .record("activities/\(id)") }

    static func key(of value: Activity) -> UInt { value.id }

    /// The parent is the page the editor opened from. It only pre-selects that contact and
    /// anchors the failed-POST check: an activity belongs to its participants, not to one contact.
    static func createPath(in _: ContactID) -> String { "activities" }

    /// One participant's activities, unpaged on every supported release. The new record is there
    /// because the anchor was posted as a participant. The page's contact is the anchor while the
    /// draft keeps it, so a page shows what the check read.
    static func list(for draft: ActivityDraft, in contact: ContactID) -> Locator.List {
        let anchor = draft.participants.contains(contact) ? contact : draft.participants.min() ?? contact
        return Locator.List(path: "contacts/\(anchor.rawValue)/activities", itemsKey: "activities", paged: false)
    }

    /// Every activity the snapshot holds: the anchor can be any participant.
    static func knownKeys(in _: ContactID, of snapshot: Snapshot) -> Set<UInt> {
        Set(snapshot.directory.activities.map(\.id))
    }

    /// The participants are the `contacts` IDs; Go's `omitempty` drops an empty list.
    static func parse(_ record: JSONObject) -> Activity? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .string(let title)? = record["title"],
              case .string(let rawDate)? = record["date"], let date = WireTime.parse(rawDate),
              case .string(let location)? = record["location"],
              case .string(let description)? = record["description"]
        else { return nil }
        var participants: Set<ContactID> = []
        switch record["contacts"] ?? .null {
        case .null:
            break
        case .array(let contacts):
            for contact in contacts {
                guard case .object(let contact) = contact, case .integer(let id)? = contact["ID"], id > 0 else { return nil }
                participants.insert(ContactID(rawValue: UInt(id)))
            }
        default:
            return nil
        }
        return Activity(id: UInt(id), title: title, date: date, location: location, description: description,
                        participants: participants)
    }

    static func draft(of value: Activity) -> ActivityDraft {
        ActivityDraft(title: value.title, day: CalendarDay(value.date, in: .gmt), location: value.location,
                      description: value.description, participants: value.participants)
    }

    static func newDraft(today: Date) -> ActivityDraft {
        ActivityDraft(title: "", day: CalendarDay(today, in: .current), location: "", description: "", participants: [])
    }

    /// Today on this phone's calendar, with the page's contact already chosen.
    static func newDraft(in contact: ContactID, today: Date) -> ActivityDraft {
        var draft = newDraft(today: today)
        draft.participants = [contact]
        return draft
    }

    /// An untouched date is left out, so the server's own string goes back unchanged. So is an
    /// untouched set of participants: without `contact_ids` every release keeps them, and a
    /// participant someone added since the second GET survives.
    static func edits(_ draft: ActivityDraft, from base: ActivityDraft) -> JSONObject {
        var edits: JSONObject = [:]
        if draft.title != base.title { edits["title"] = .string(draft.title) }
        if draft.day != base.day { edits["date"] = .string(draft.day.wireMidnight) }
        if draft.location != base.location { edits["location"] = .string(draft.location) }
        if draft.description != base.description { edits["description"] = .string(draft.description) }
        if draft.participants != base.participants { edits["contact_ids"] = contactIDs(draft.participants) }
        return edits
    }

    static func newRecord(_ draft: ActivityDraft, in _: ContactID) -> JSONObject {
        [
            "title": .string(draft.title), "date": .string(draft.day.wireMidnight), "location": .string(draft.location),
            "description": .string(draft.description), "contact_ids": contactIDs(draft.participants),
        ]
    }

    /// In form order, top to bottom.
    static func problems(_ draft: ActivityDraft) -> [String] {
        var problems: [String] = []
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("Give the activity a title.") }
        if draft.title.unicodeScalars.count > titleLimit {
            problems.append("A title can hold up to \(titleLimit.formatted()) characters.")
        }
        if draft.location.unicodeScalars.count > locationLimit {
            problems.append("A location can hold up to \(locationLimit.formatted()) characters.")
        }
        if draft.description.unicodeScalars.count > descriptionLimit {
            problems.append("A description can hold up to \(descriptionLimit.formatted()) characters.")
        }
        // Legal on the server, but no contact page would show it.
        if draft.participants.isEmpty { problems.append("Choose at least one person.") }
        return problems
    }

    /// Never nil: a save is an upsert by id, and rebuilding the directory moves the activity
    /// between participants' pages.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<Activity>) -> Snapshot? {
        switch change {
        case .saved(let activity): snapshot.replacing(directory: snapshot.directory.upserting(activity))
        case .deleted(let activity): snapshot.replacing(directory: snapshot.directory.removingActivity(activity.id))
        }
    }

    private static func contactIDs(_ participants: Set<ContactID>) -> JSONValue {
        .array(participants.sorted().map { .integer(Int64($0.rawValue)) })
    }
}
