import Foundation

struct ContactID: Hashable, Comparable, Sendable {
    let rawValue: UInt
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// A birthday as Meerkat stores it: `YYYY-MM-DD`, or `--MM-DD` when the year is unknown.
/// Only real calendar dates are representable; anything else Meerkat holds (CardDAV can store
/// any string, the validator accepts `2023-02-30`) parses to nil and shows as no birthday.
struct PartialDate: Hashable, Sendable {
    let year: Int?
    let month: Int
    let day: Int

    init?(meerkat raw: String) {
        let s = Array(raw.trimmingCharacters(in: .whitespaces).utf8)
        func number(_ range: Range<Int>) -> Int? { asciiDecimal(s[range]) }
        let dash = UInt8(ascii: "-")
        let year: Int?
        let rest: Int
        if s.count == 10, s[4] == dash, s[7] == dash, let y = number(0..<4) {
            year = y
            rest = 5
        } else if s.count == 7, s[0] == dash, s[1] == dash, s[4] == dash {
            year = nil
            rest = 2
        } else {
            return nil
        }
        guard let month = number(rest..<rest + 2), let day = number(rest + 3..<rest + 5),
              (1...12).contains(month),
              (1...daysIn(month: month, year: year)).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// A picked day, with or without its year.
    init(_ day: CalendarDay, yearKnown: Bool) {
        year = yearKnown ? day.year : nil
        month = day.month
        self.day = day.day
    }

    /// The inverse of `init?(meerkat:)`.
    var meerkatString: String {
        let monthDay = String(format: "%02d-%02d", month, day)
        guard let year else { return "--" + monthDay }
        return String(format: "%04d-", year) + monthDay
    }

    func age(on date: Date, calendar: Calendar) -> Int? {
        guard let year else { return nil }
        let today = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = today.year, let m = today.month, let d = today.day else { return nil }
        let reached = (m, d) >= (month, day)
        return y - year - (reached ? 0 : 1)
    }
}

func asciiDecimal(_ bytes: ArraySlice<UInt8>) -> Int? {
    var n = 0
    for byte in bytes {
        guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
        n = n * 10 + Int(byte - UInt8(ascii: "0"))
    }
    return n
}

func daysIn(month: Int, year: Int?) -> Int {
    switch month {
    case 2:
        guard let year else { return 29 }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return leap ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
}

/// The server's name for a contact's current full photo, such as `<uuid>_photo.jpg`. Meerkat
/// makes a new one on every upload, so equal refs mean the same picture. Never used as a path.
struct PhotoRef: Hashable, Sendable {
    let serverName: String

    /// Nil for "", Meerkat's value for no photo.
    init?(meerkat raw: String) {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        serverName = name
    }
}

/// Bytes that start like a JPEG and fit the size cap, so a proxy's error page or a runaway body
/// is never saved or shown as a photo. Meerkat sends at most 400×400 pixels.
struct PhotoJPEG: Hashable, Sendable {
    static let maxBytes = 2 * 1024 * 1024

    let data: Data

    init?(_ data: Data) {
        guard data.count <= Self.maxBytes, data.starts(with: [0xFF, 0xD8, 0xFF]) else { return nil }
        self.data = data
    }
}

/// A thumbnail that Meerkat after 1.8.0 serves at a path (#118). The app never follows the path the
/// server sent: it keeps the version and builds the request itself.
struct ThumbnailRef: Hashable, Sendable {
    let contact: ContactID
    /// Meerkat's `v`: the thumbnail file's unique name, new with each picture.
    let version: String

    init?(contact: ContactID, version: String) {
        guard !version.isEmpty else { return nil }
        self.contact = contact
        self.version = version
    }

    /// Nil unless `raw` is exactly `/api/v1/contacts/<contact>/profile_picture?thumbnail=true&v=<version>`
    /// in any order of the two query items.
    init?(meerkat raw: String, of contact: ContactID) {
        guard let parts = URLComponents(string: raw), parts.scheme == nil, parts.host == nil,
              parts.path == "/api/v1/contacts/\(contact.rawValue)/profile_picture",
              let items = parts.queryItems, items.count == 2,
              items.contains(URLQueryItem(name: "thumbnail", value: "true")),
              let version = items.first(where: { $0.name == "v" })?.value
        else { return nil }
        self.init(contact: contact, version: version)
    }
}

/// A contact's list thumbnail.
enum Thumbnail: Hashable, Sendable {
    case none
    /// From Meerkat 1.8.0's data URL, or made on the phone for an upload until the next refresh.
    case inline(Data)
    case fetched(ThumbnailRef, Data)
    /// Not fetched yet. `stale` is the picture the row showed before, kept until the fetch lands.
    case pending(ThumbnailRef, stale: Data?)

    var jpeg: Data? {
        switch self {
        case .none: nil
        case .inline(let data), .fetched(_, let data): data
        case .pending(_, let stale): stale
        }
    }

    var pending: ThumbnailRef? {
        if case .pending(let ref, _) = self { ref } else { nil }
    }

    /// A fresh refresh's value, given what the row held before: the same version keeps its bytes
    /// with no request, and any other keeps showing the old picture until its fetch lands.
    func carryingOver(_ previous: Thumbnail) -> Thumbnail {
        guard case .pending(let ref, _) = self else { return self }
        if case .fetched(ref, let data) = previous { return .fetched(ref, data) }
        return .pending(ref, stale: previous.jpeg)
    }
}

struct Person: Identifiable, Hashable, Sendable {
    let id: ContactID
    let firstName: String
    let lastName: String
    let nickname: String
    let birthday: PartialDate?
    var isArchived: Bool
    var thumbnail: Thumbnail
    var photo: PhotoRef?
    var details: ContactDetails
    /// In Meerkat's order. Matched exactly, as Meerkat's `circle` filter does.
    var circles: [String] = []

    /// First "Nickname" Last, as Meerkat's contact list shows it (`contactDisplayName` with
    /// `nickname: true`, `frontend/src/utils/contactName.ts`, 1.8.0). Empty parts are dropped.
    var displayName: String {
        let nick = nickname.trimmingCharacters(in: .whitespaces)
        let name = Self.joined([firstName, nick.isEmpty ? "" : "\"\(nick)\"", lastName])
        return name.isEmpty ? "Unnamed" : name
    }

    /// First and last name only. The list sorts by it, so Sophia "Ace" Allen sorts under S, the
    /// way her row starts. A contact with neither sorts by `displayName`.
    var sortName: String {
        let name = firstLastName
        return name.isEmpty ? displayName : name
    }

    var firstLastName: String { Self.joined([firstName, lastName]) }

    static func joined(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// One relationship row, owned by `owner`. `label` is Meerkat's free-text `type`, read from the
/// owner's side: label "Child" means "the other person is the owner's child".
struct RelationshipRow: Hashable, Sendable {
    let id: UInt
    let owner: ContactID
    let label: String
    let linked: ContactID?
    /// The row's own copies. Meerkat does not keep them in sync with a linked contact, so they
    /// are shown only for unlinked people or a link that points outside the snapshot.
    let name: String
    let birthday: PartialDate?
    /// Meerkat's raw value: "", male, female, other or prefer_not_to_say.
    var gender = ""
}

enum RelatedPerson: Hashable, Sendable {
    case contact(Person)
    case unlinked(name: String, birthday: PartialDate?, gender: String = "")

    var displayName: String {
        switch self {
        case .contact(let person): person.displayName
        case .unlinked(let name, _, _): name
        }
    }

    var birthday: PartialDate? {
        switch self {
        case .contact(let person): person.birthday
        case .unlinked(_, let birthday, _): birthday
        }
    }

    /// Meerkat's raw value. A linked contact's own, never the row's copy, as with `birthday`.
    var gender: String {
        switch self {
        case .contact(let person): person.details.gender
        case .unlinked(_, _, let gender): gender
        }
    }
}

struct Tie: Identifiable, Hashable, Sendable {
    enum Direction: Hashable, Sendable {
        case outgoing
        case incoming
    }

    struct ID: Hashable, Sendable {
        let direction: Direction
        let rowID: UInt
    }

    let rowID: UInt
    let direction: Direction
    let label: String
    let other: RelatedPerson

    var id: ID { ID(direction: direction, rowID: rowID) }

    var caption: String {
        switch direction {
        case .outgoing: label
        case .incoming: "\(label) of"
        }
    }
}

/// An activity with the participants to show beside it, in display order. On a contact's page,
/// `people` leaves that contact out.
struct ActivityEntry: Identifiable, Hashable, Sendable {
    let activity: Activity
    let people: [Person]

    var id: UInt { activity.id }
}

struct ContactPage: Sendable {
    let person: Person
    let outgoing: [Tie]
    let incoming: [Tie]
    /// Newest first.
    let activities: [ActivityEntry]
}

/// The contact list's order, in the menu's order. Meerkat's web app sorts by the same keys, and also
/// at random, which Moor Cat leaves out. The raw values are stored in UserDefaults: never rename one.
enum ContactSort: String, CaseIterable, Hashable, Sendable {
    case nameAscending = "name-asc"
    case nameDescending = "name-desc"
    /// By id, as the web app does: a contact added later has a higher one.
    case newestFirst = "id-desc"
    case oldestFirst = "id-asc"

    var name: String {
        switch self {
        case .nameAscending: "Name A–Z"
        case .nameDescending: "Name Z–A"
        case .newestFirst: "Recently Added"
        case .oldestFirst: "Oldest First"
        }
    }
}

struct Directory: Sendable {
    /// De-duplicated, in input order: incoming ties follow this order, so a copy rebuilt with
    /// `Directory(people:rows:)` needs it as it is.
    let rows: [RelationshipRow]
    /// Each activity once, newest first.
    let activities: [Activity]
    /// Every circle of a non-archived contact once, in display order. Built from the contacts, not
    /// `GET /contacts/circles`, which also names circles of archived and deleted contacts.
    let circles: [String]
    private let peopleByID: [ContactID: Person]
    private let outgoingByOwner: [ContactID: [RelationshipRow]]
    private let incomingByTarget: [ContactID: [RelationshipRow]]
    private let activitiesByParticipant: [ContactID: [Activity]]
    private let sortedIDs: [ContactID]
    private let displayRank: [ContactID: Int]
    private let searchKeys: [ContactID: String]

    /// Later duplicates of a contact, row or activity id win: offset paging can repeat one during
    /// a refresh.
    init(people: [Person], rows: [RelationshipRow], activities: [Activity] = []) {
        let peopleByID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var seenRows = Set<UInt>()
        let rows = Array(rows.reversed().filter { seenRows.insert($0.id).inserted }.reversed())

        self.rows = rows
        self.peopleByID = peopleByID
        outgoingByOwner = Dictionary(grouping: rows, by: \.owner)
        var incomingByTarget: [ContactID: [RelationshipRow]] = [:]
        for row in rows {
            if let target = row.linked { incomingByTarget[target, default: []].append(row) }
        }
        self.incomingByTarget = incomingByTarget
        let activities = Dictionary(activities.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            .values.newestFirst()
        self.activities = activities
        var activitiesByParticipant: [ContactID: [Activity]] = [:]
        for activity in activities {
            for participant in activity.participants {
                activitiesByParticipant[participant, default: []].append(activity)
            }
        }
        self.activitiesByParticipant = activitiesByParticipant
        let sortedIDs = peopleByID.values.sorted { a, b in
            switch a.sortName.localizedStandardCompare(b.sortName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.id < b.id
            }
        }.map(\.id)
        self.sortedIDs = sortedIDs
        circles = Set(peopleByID.values.filter { !$0.isArchived }.flatMap(\.circles))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        displayRank = Dictionary(uniqueKeysWithValues: sortedIDs.enumerated().map { ($1, $0) })

        let unlinkedNames = Dictionary(grouping: rows.filter { $0.linked == nil }, by: \.owner)
            .mapValues { $0.map(\.name) }
        searchKeys = peopleByID.mapValues { person in
            let fields = [person.firstName, person.lastName, person.nickname]
                + person.details.emails.map(\.value) + person.details.phones.map(\.value)
                + (unlinkedNames[person.id] ?? [])
            return Self.fold(fields.joined(separator: "\n"))
        }
    }

    static let empty = Directory(people: [], rows: [])

    var contactIDs: [ContactID] { peopleByID.keys.sorted() }

    /// Every person once, in display order.
    var people: [Person] { sortedIDs.compactMap { peopleByID[$0] } }

    /// How many contacts, archived ones too, hold a value that shows under this custom field name.
    func contactCount(withCustomField name: String) -> Int {
        peopleByID.values.count { !($0.details.customFields[name] ?? "").allSatisfy(\.isWhitespace) }
    }

    /// With a circle, only its members; the circle name must match exactly. An empty query lists
    /// archived contacts only with `includeArchived`, in their place; a search lists them after the others.
    func search(_ query: String, circle: String? = nil, includeArchived: Bool = false,
                sort: ContactSort = .nameAscending) -> [Person] {
        let tokens = Self.fold(query).split(whereSeparator: \.isWhitespace)
        let sorted = people(in: sort)
        let people = circle.map { circle in sorted.filter { $0.circles.contains(circle) } } ?? sorted
        guard !tokens.isEmpty else { return includeArchived ? people : people.filter { !$0.isArchived } }
        let hits = people.filter { person in
            let key = searchKeys[person.id] ?? ""
            return tokens.allSatisfy { key.contains($0) }
        }
        return hits.filter { !$0.isArchived } + hits.filter(\.isArchived)
    }

    private func people(in sort: ContactSort) -> [Person] {
        switch sort {
        case .nameAscending: people
        case .nameDescending: people.reversed()
        case .newestFirst: people.sorted { $0.id > $1.id }
        case .oldestFirst: people.sorted { $0.id < $1.id }
        }
    }

    func page(for id: ContactID) -> ContactPage? {
        guard let person = peopleByID[id] else { return nil }
        let ownRows = outgoingByOwner[id] ?? []
        let outgoing = ownRows.map { row in
            Tie(rowID: row.id, direction: .outgoing, label: row.label, other: resolve(row.linked, row))
        }
        let namedByOutgoingRows = Set(ownRows.compactMap(\.linked))
        let incoming = (incomingByTarget[id] ?? [])
            .filter { !namedByOutgoingRows.contains($0.owner) }
            .map { row in
                Tie(rowID: row.id, direction: .incoming, label: row.label, other: resolve(row.owner, row))
            }
        let activities = (activitiesByParticipant[id] ?? []).map { entry($0, excluding: id) }
        return ContactPage(person: person, outgoing: outgoing, incoming: incoming, activities: activities)
    }

    /// Every activity whose title, description, location or participants' names hold the query,
    /// newest first. Folded like `Journal.matching`. A name counts as it shows, with the nickname,
    /// and as first and last name alone.
    func activityEntries(matching query: String) -> [ActivityEntry] {
        let entries = activities.map { entry($0) }
        let folded = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !folded.isEmpty else { return entries }
        return entries.filter { entry in
            let activity = entry.activity
            let fields = [activity.title, activity.description, activity.location]
                + entry.people.flatMap { [$0.displayName, $0.firstLastName] }
            return Self.fold(fields.joined(separator: "\n")).contains(folded)
        }
    }

    func activityEntry(_ id: UInt) -> ActivityEntry? {
        activities.first { $0.id == id }.map { entry($0) }
    }

    private func entry(_ activity: Activity, excluding contact: ContactID? = nil) -> ActivityEntry {
        ActivityEntry(
            activity: activity,
            people: activity.participants.filter { $0 != contact }.compactMap { peopleByID[$0] }
                .sorted { (displayRank[$0.id] ?? 0) < (displayRank[$1.id] ?? 0) }
        )
    }

    /// Nil when the contact isn't in the directory.
    func updatingDetails(of id: ContactID, _ change: (inout ContactDetails) -> Void) -> Directory? {
        updating(id) { change(&$0.details) }
    }

    /// Nil when the contact isn't in the directory.
    func updatingPhoto(of id: ContactID, to photo: PhotoRef, thumbnail: Data) -> Directory? {
        updating(id) { person in
            person.photo = photo
            person.thumbnail = .inline(thumbnail)
        }
    }

    /// The directory after Meerkat 1.8.0 archives or unarchives the contact: archiving deletes
    /// their reminders, and unarchiving brings none back. Idempotent; nil for an unknown id.
    func settingArchived(_ id: ContactID, _ archived: Bool) -> Directory? {
        updating(id) { person in
            person.isArchived = archived
            if archived { person.details.reminders = .empty }
        }
    }

    /// The pending thumbnails in the order the Contacts list shows them, archived contacts last.
    var pendingThumbnails: [ThumbnailRef] {
        let people = people
        return (people.filter { !$0.isArchived } + people.filter(\.isArchived)).compactMap(\.thumbnail.pending)
    }

    /// Each person's thumbnail as `Thumbnail.carryingOver` makes it from their thumbnail in `previous`.
    func carryingThumbnails(from previous: Directory) -> Directory {
        updatingEveryone { person in
            guard let before = previous.person(person.id) else { return }
            person.thumbnail = person.thumbnail.carryingOver(before.thumbnail)
        }
    }

    /// Lands fetched thumbnails on the people still waiting for that exact version.
    func filling(_ fetched: [ThumbnailRef: Data]) -> Directory {
        updatingEveryone { person in
            if let ref = person.thumbnail.pending, let data = fetched[ref] { person.thumbnail = .fetched(ref, data) }
        }
    }

    private func updatingEveryone(_ change: (inout Person) -> Void) -> Directory {
        Directory(people: people.map { person in
            var person = person
            change(&person)
            return person
        }, rows: rows, activities: activities)
    }

    private func updating(_ id: ContactID, _ change: (inout Person) -> Void) -> Directory? {
        guard var person = peopleByID[id] else { return nil }
        change(&person)
        return Directory(people: people.map { $0.id == id ? person : $0 }, rows: rows, activities: activities)
    }

    /// Replaces the person with their id, or adds them. The rows and activities stay as they are.
    func upserting(_ person: Person) -> Directory {
        Directory(people: people + [person], rows: rows, activities: activities)
    }

    /// Replaces the activity with its id, or adds it. `init` keeps the last copy and re-indexes
    /// the participants.
    func upserting(_ activity: Activity) -> Directory {
        Directory(people: people, rows: rows, activities: activities + [activity])
    }

    func removingActivity(_ id: UInt) -> Directory {
        Directory(people: people, rows: rows, activities: activities.filter { $0.id != id })
    }

    /// Replaces the row with its id in place, so a tie keeps its spot on the page, or adds it last.
    func upserting(_ row: RelationshipRow) -> Directory {
        let rows = rows.contains { $0.id == row.id } ? rows.map { $0.id == row.id ? row : $0 } : rows + [row]
        return Directory(people: people, rows: rows, activities: activities)
    }

    func removingRow(_ id: UInt) -> Directory {
        Directory(people: people, rows: rows.filter { $0.id != id }, activities: activities)
    }

    /// The directory after Meerkat 1.8.0 deletes the contact (`DeleteContactCascade`): the person
    /// and their own rows go, other contacts' rows to them stay unlinked with their own name,
    /// birthday and gender, and every activity stays without them. Their notes, reminders and jobs
    /// go with the person. Idempotent; an unknown id changes nothing.
    func removingPerson(_ id: ContactID) -> Directory {
        let rows = rows.filter { $0.owner != id }.map { row in
            guard row.linked == id else { return row }
            return RelationshipRow(id: row.id, owner: row.owner, label: row.label, linked: nil, name: row.name,
                                   birthday: row.birthday, gender: row.gender)
        }
        let activities = activities.map { activity in
            guard activity.participants.contains(id) else { return activity }
            return Activity(id: activity.id, title: activity.title, date: activity.date, location: activity.location,
                            description: activity.description, participants: activity.participants.subtracting([id]))
        }
        return Directory(people: people.filter { $0.id != id }, rows: rows, activities: activities)
    }

    func person(_ id: ContactID) -> Person? { peopleByID[id] }

    private func resolve(_ id: ContactID?, _ row: RelationshipRow) -> RelatedPerson {
        if let id, let person = peopleByID[id] { return .contact(person) }
        return .unlinked(name: row.name, birthday: row.birthday, gender: row.gender)
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// One account's contacts, its journal, its field choices, and when the server sent them.
/// `fetchedAt` is saved with the data, so after a relaunch it still says how old the contacts are.
struct Snapshot: Sendable {
    let directory: Directory
    let journal: Journal
    let fieldSettings: FieldSettings
    let fetchedAt: Date

    /// `fetchedAt` stays: it says when the server last sent everything.
    func replacing(directory: Directory? = nil, journal: Journal? = nil, fieldSettings: FieldSettings? = nil) -> Snapshot {
        Snapshot(directory: directory ?? self.directory, journal: journal ?? self.journal,
                 fieldSettings: fieldSettings ?? self.fieldSettings, fetchedAt: fetchedAt)
    }
}
