import Foundation

/// Where a new activity starts: on a contact's page, or on the Activities tab. An activity belongs
/// to its participants, if it has any, never to one contact.
enum ActivityHome: Hashable, Sendable {
    case contact(ContactID)
    case tab
}

/// Every field a user sets on a Meerkat activity.
struct ActivityDraft: Equatable, Sendable {
    var title: String
    /// The UTC day, as for notes: Meerkat's web UI stores a picked day at midnight UTC.
    private(set) var day: CalendarDay
    /// The last day, for an activity over several days. Meerkat refuses one before `day`.
    var endDay: CalendarDay?
    var location: String
    var description: String
    var participants: Set<ContactID>

    /// A start after the end takes the end along, so the activity keeps its length. Any other start
    /// leaves the end as it is.
    mutating func start(on newDay: CalendarDay) {
        if let endDay, newDay > endDay { self.endDay = newDay.adding(days: day.days(until: endDay)) }
        day = newDay
    }
}

enum ActivityResource: EditableResource {
    /// Meerkat's validator limits, counted in runes (Unicode scalars).
    static let titleLimit = 200
    static let locationLimit = 300
    static let descriptionLimit = 2000

    static let replyKey = "activity"
    /// The participants as contact records, whose names and photos change with the contact.
    static let expansionKeys: Set<String> = ["contacts"]
    static let imageSlot: ImageSlot<Activity>? = ImageSlot(item: { .activity($0.id) }, ref: \.image)

    static func locate(_ id: UInt) -> Locator { .record("activities/\(id)") }

    static func key(of value: Activity) -> UInt { value.id }

    /// The home only pre-selects its contact and anchors the failed-POST check.
    static func createPath(in _: ActivityHome) -> String { "activities" }

    /// One participant's activities, unpaged on every supported release. The new record is there
    /// because the anchor was posted as a participant. The page's contact is the anchor while the
    /// draft keeps it, so a page shows what the check read. With no participants only the list of
    /// all activities holds the record; without `include=contacts` every activity there would look
    /// like one with no participants.
    static func list(for draft: ActivityDraft, in home: ActivityHome) -> Locator.List {
        let anchor: ContactID? = if case .contact(let id) = home, draft.participants.contains(id) {
            id
        } else {
            draft.participants.min()
        }
        guard let anchor else {
            return Locator.List(path: "activities", itemsKey: "activities", paged: true,
                                query: [URLQueryItem(name: "include", value: "contacts")])
        }
        return Locator.List(path: "contacts/\(anchor.rawValue)/activities", itemsKey: "activities", paged: false)
    }

    /// Every activity the snapshot holds: the check can read any participant's list, or all of them.
    static func knownKeys(in _: ActivityHome, of snapshot: Snapshot) -> Set<UInt> {
        Set(snapshot.directory.activities.map(\.id))
    }

    /// The participants are the `contacts` IDs; Go's `omitempty` drops an empty list. Meerkat 1.8.0
    /// has no `end_date` and no `image`.
    static func parse(_ record: JSONObject) -> Activity? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .string(let title)? = record["title"],
              case .string(let rawDate)? = record["date"], let date = WireTime.parse(rawDate),
              case .string(let location)? = record["location"],
              case .string(let description)? = record["description"]
        else { return nil }
        let endDate: Date?
        switch record["end_date"] ?? .null {
        case .null: endDate = nil
        case .string(let raw):
            guard let date = WireTime.parse(raw) else { return nil }
            endDate = date
        default: return nil
        }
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
        return Activity(id: UInt(id), title: title, date: date, endDate: endDate, location: location,
                        description: description, participants: participants, image: PhotoRef(meerkat: record["image"]))
    }

    static func draft(of value: Activity) -> ActivityDraft {
        ActivityDraft(title: value.title, day: CalendarDay(value.date, in: .gmt),
                      endDay: value.endDate.map { CalendarDay($0, in: .gmt) }, location: value.location,
                      description: value.description, participants: value.participants)
    }

    static func newDraft(today: Date) -> ActivityDraft {
        ActivityDraft(title: "", day: CalendarDay(today, in: .current), endDay: nil, location: "", description: "",
                      participants: [])
    }

    /// Today on this phone's calendar, with a contact page's contact already chosen.
    static func newDraft(in home: ActivityHome, today: Date) -> ActivityDraft {
        var draft = newDraft(today: today)
        if case .contact(let id) = home { draft.participants = [id] }
        return draft
    }

    /// An end on the first day is no end, as Meerkat stores it.
    static func normalized(_ draft: ActivityDraft) -> ActivityDraft {
        var draft = draft
        if draft.endDay == draft.day { draft.endDay = nil }
        return draft
    }

    /// An untouched date is left out, so the server's own string goes back unchanged. So is an
    /// untouched set of participants: without `contact_ids` every release keeps them, and a
    /// participant someone added since the second GET survives.
    static func edits(_ draft: ActivityDraft, from base: ActivityDraft) -> JSONObject {
        var edits: JSONObject = [:]
        if draft.title != base.title { edits["title"] = .string(draft.title) }
        if draft.day != base.day { edits["date"] = .string(draft.day.wireMidnight) }
        if draft.endDay != base.endDay { edits["end_date"] = draft.endDay.map { .string($0.wireMidnight) } ?? .null }
        if draft.location != base.location { edits["location"] = .string(draft.location) }
        if draft.description != base.description { edits["description"] = .string(draft.description) }
        if draft.participants != base.participants { edits["contact_ids"] = contactIDs(draft.participants) }
        return edits
    }

    /// With no end there is no `end_date`: Meerkat 1.8.0 has no such key.
    static func newRecord(_ draft: ActivityDraft, in _: ActivityHome) -> JSONObject {
        var record: JSONObject = [
            "title": .string(draft.title), "date": .string(draft.day.wireMidnight), "location": .string(draft.location),
            "description": .string(draft.description), "contact_ids": contactIDs(draft.participants),
        ]
        if let end = draft.endDay { record["end_date"] = .string(end.wireMidnight) }
        return record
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
