import Foundation

/// The server's name for the current picture of a contact, a note or an activity, such as
/// `<uuid>_photo.jpg`. Meerkat makes a new one on every upload, so equal refs mean the same
/// picture. Never used as a path.
struct PhotoRef: Hashable, Sendable {
    let serverName: String

    /// Nil for "", Meerkat's value for no photo.
    init?(meerkat raw: String) {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        serverName = name
    }
}

/// A record that can carry one image on Meerkat 2.0.
enum ImagedItem: Hashable, Sendable {
    case note(UInt), activity(UInt)

    var imagePath: String {
        switch self {
        case .note(let id): "notes/\(id)/image"
        case .activity(let id): "activities/\(id)/image"
        }
    }
}

/// One picture on the server. A new picture for the same contact or item is a new key.
enum PhotoKey: Hashable, Sendable {
    case contact(ContactID, PhotoRef)
    case item(ImagedItem, PhotoRef)
}

/// Bytes that start like a JPEG and fit the size cap, so a proxy's error page or a runaway body
/// is never saved or shown as a photo. Meerkat stores a contact's photo at up to 400×400 pixels and
/// an item's image at up to 1600×1600, which can take a few megabytes.
struct PhotoJPEG: Hashable, Sendable {
    static let maxBytes = 8 * 1024 * 1024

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
    var displayName: String { Self.displayName(first: firstName, nickname: nickname, last: lastName) }

    static func displayName(first: String, nickname: String, last: String) -> String {
        let nick = nickname.trimmingCharacters(in: .whitespaces)
        let name = joined([first, nick.isEmpty ? "" : "\"\(nick)\"", last])
        return name.isEmpty ? "Unnamed" : name
    }

    /// First and last name only. The list sorts by it, so Sophia "Ace" Allen sorts under S, the
    /// way her row starts. A contact with neither sorts by `displayName`.
    var sortName: String {
        let name = firstLastName
        return name.isEmpty ? displayName : name
    }

    var firstLastName: String { Self.joined([firstName, lastName]) }

    var photoKey: PhotoKey? { photo.map { .contact(id, $0) } }

    var ageReference: AgeReference {
        guard details.isDeceased else { return .today }
        guard let date = details.deceasedDate, let year = date.year else { return .unknown }
        return .death(CalendarDay(year, date.month, date.day))
    }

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
    var linked: ContactID?
    /// The row's own copies. Meerkat does not keep them in sync with a linked contact, so they
    /// are shown only for unlinked people or a link that points outside the snapshot.
    let name: String
    let birthday: PartialDate?
    /// Meerkat's raw value: "", male, female, other or prefer_not_to_say.
    var gender = ""
    let period: Period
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

    /// Meerkat keeps no death on a relationship row, so an unlinked relative counts as living.
    var ageReference: AgeReference {
        switch self {
        case .contact(let person): person.ageReference
        case .unlinked: .today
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
    let period: Period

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
    /// Ideas first, then given, then received, each in Meerkat's order.
    let gifts: [GiftEntry]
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
    /// Each gift once, in Meerkat's order.
    let gifts: [Gift]
    /// Every circle of a non-archived contact once, in display order. Built from the contacts, not
    /// `GET /contacts/circles`, which also names circles of archived and deleted contacts.
    let circles: [String]
    private let peopleByID: [ContactID: Person]
    private let outgoingByOwner: [ContactID: [RelationshipRow]]
    private let incomingByTarget: [ContactID: [RelationshipRow]]
    private let activitiesByParticipant: [ContactID: [Activity]]
    private let giftsByContact: [ContactID: [Gift]]
    private let sortedIDs: [ContactID]
    private let displayRank: [ContactID: Int]
    private let searchKeys: [ContactID: String]
    /// The names an activity is found by.
    private let nameKeys: [ContactID: SearchKey]

    /// Later duplicates of a contact, row, activity or gift id win: offset paging can repeat one during
    /// a refresh.
    init(people: [Person], rows: [RelationshipRow], activities: [Activity] = [], gifts: [Gift] = []) {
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
        let gifts = Dictionary(gifts.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }).values.newestFirst()
        self.gifts = gifts
        var giftsByContact: [ContactID: [Gift]] = [:]
        for gift in gifts {
            for contact in gift.contacts { giftsByContact[contact, default: []].append(gift) }
        }
        self.giftsByContact = giftsByContact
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
        nameKeys = peopleByID.mapValues { SearchKey("\($0.displayName)\n\($0.firstLastName)") }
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
            Tie(rowID: row.id, direction: .outgoing, label: row.label, other: resolve(row.linked, row),
                period: row.period)
        }
        let namedByOutgoingRows = Set(ownRows.compactMap(\.linked))
        let incoming = (incomingByTarget[id] ?? [])
            .filter { !namedByOutgoingRows.contains($0.owner) }
            .map { row in
                Tie(rowID: row.id, direction: .incoming, label: row.label, other: resolve(row.owner, row),
                    period: row.period)
            }
        let activities = (activitiesByParticipant[id] ?? []).map { entry($0, excluding: id) }
        let gifts = Dictionary(grouping: giftsByContact[id] ?? [], by: \.status.rank).sorted { $0.key < $1.key }
            .flatMap(\.value).map { GiftEntry(gift: $0, people: shown($0.contacts, excluding: id)) }
        return ContactPage(person: person, outgoing: outgoing, incoming: incoming, activities: activities, gifts: gifts)
    }

    /// Every activity whose title, description, location or participants' names hold the query,
    /// newest first. Folded like `Journal.matching`. A name counts as it shows, with the nickname,
    /// and as first and last name alone.
    func activityEntries(matching query: String) -> [ActivityEntry] {
        let phrase = SearchKey(query: query)
        return activities.filter { activity in
            activity.searchKey.contains(phrase)
                || activity.participants.contains { nameKeys[$0]?.contains(phrase) == true }
        }.map { entry($0) }
    }

    func activityEntry(_ id: UInt) -> ActivityEntry? {
        activities.first { $0.id == id }.map { entry($0) }
    }

    private func entry(_ activity: Activity, excluding contact: ContactID? = nil) -> ActivityEntry {
        ActivityEntry(activity: activity, people: shown(activity.participants, excluding: contact))
    }

    /// The people of a shared record that the directory holds, in display order.
    private func shown(_ contacts: Set<ContactID>, excluding contact: ContactID?) -> [Person] {
        contacts.filter { $0 != contact }.compactMap { peopleByID[$0] }
            .sorted { (displayRank[$0.id] ?? 0) < (displayRank[$1.id] ?? 0) }
    }

    /// Every change to a directory goes through here, so what it doesn't name stays.
    private func replacing(people: [Person]? = nil, rows: [RelationshipRow]? = nil, activities: [Activity]? = nil,
                           gifts: [Gift]? = nil) -> Directory {
        Directory(people: people ?? self.people, rows: rows ?? self.rows, activities: activities ?? self.activities,
                  gifts: gifts ?? self.gifts)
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

    /// The directory after Meerkat removes the contact's photo. Idempotent; nil for an unknown id.
    func removingPhoto(of id: ContactID) -> Directory? {
        updating(id) { person in
            person.photo = nil
            person.thumbnail = .none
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
        replacing(people: people.map { person in
            var person = person
            change(&person)
            return person
        })
    }

    private func updating(_ id: ContactID, _ change: (inout Person) -> Void) -> Directory? {
        guard var person = peopleByID[id] else { return nil }
        change(&person)
        return replacing(people: people.map { $0.id == id ? person : $0 })
    }

    /// Replaces the person with their id, or adds them.
    func upserting(_ person: Person) -> Directory {
        replacing(people: people + [person])
    }

    /// Replaces the activity with its id, or adds it. `init` keeps the last copy and re-indexes
    /// the participants.
    func upserting(_ activity: Activity) -> Directory {
        replacing(activities: activities + [activity])
    }

    func removingActivity(_ id: UInt) -> Directory {
        replacing(activities: activities.filter { $0.id != id })
    }

    /// Replaces the row with its id in place, so a tie keeps its spot on the page, or adds it last.
    func upserting(_ row: RelationshipRow) -> Directory {
        let rows = rows.contains { $0.id == row.id } ? rows.map { $0.id == row.id ? row : $0 } : rows + [row]
        return replacing(rows: rows)
    }

    func removingRow(_ id: UInt) -> Directory {
        replacing(rows: rows.filter { $0.id != id })
    }

    /// Replaces the gift with its id, or adds it. `init` keeps the last copy and re-indexes the contacts.
    func upserting(_ gift: Gift) -> Directory {
        replacing(gifts: gifts + [gift])
    }

    func removingGift(_ id: UInt) -> Directory {
        replacing(gifts: gifts.filter { $0.id != id })
    }

    /// The directory after Meerkat deletes the contact (`DeleteContactCascade`): the person
    /// and their own rows go, other contacts' rows to them stay unlinked with their own name,
    /// birthday, gender and dates, and every activity stays without them. So does every gift, except one
    /// that was only theirs. Their notes, reminders, jobs and life events go with the person.
    /// Idempotent; an unknown id changes nothing.
    func removingPerson(_ id: ContactID) -> Directory {
        let rows = rows.filter { $0.owner != id }.map { row in
            guard row.linked == id else { return row }
            var row = row
            row.linked = nil
            return row
        }
        let activities = activities.map { activity in
            var activity = activity
            activity.participants.remove(id)
            return activity
        }
        let gifts = gifts.compactMap { gift -> Gift? in
            var gift = gift
            return gift.contacts.remove(id) != nil && gift.contacts.isEmpty ? nil : gift
        }
        return replacing(people: people.filter { $0.id != id }, rows: rows, activities: activities, gifts: gifts)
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

/// Text that a search reads on each keystroke, folded once. It holds bytes because `String.contains`
/// compares character by character: over several thousand notes that took longer than a frame (#194).
struct SearchKey: Hashable, Sendable {
    private let bytes: [UInt8]

    /// Composed after the fold, so that equal text has equal bytes.
    init(_ text: String) {
        bytes = Array(Directory.fold(text).precomposedStringWithCanonicalMapping.utf8)
    }

    /// What the user typed, without the space around it.
    init(query: String) {
        self.init(query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var isEmpty: Bool { bytes.isEmpty }

    /// True for an empty phrase.
    func contains(_ phrase: SearchKey) -> Bool {
        phrase.isEmpty || bytes.withUnsafeBytes { text in
            phrase.bytes.withUnsafeBytes { text.count > 0 && memmem(text.baseAddress!, text.count, $0.baseAddress!, $0.count) != nil }
        }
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

    /// Every picture that the snapshot's records name.
    var photoKeys: Set<PhotoKey> {
        let people = directory.people
        let notes = people.flatMap(\.details.notes.notes) + journal.notes
        return Set(people.compactMap(\.photoKey) + notes.compactMap(\.photoKey)
            + directory.activities.compactMap(\.photoKey))
    }

    /// The snapshot after Meerkat deletes the contact.
    func removingPerson(_ id: ContactID) -> Snapshot {
        replacing(directory: directory.removingPerson(id), fieldSettings: fieldSettings.forgetting(id))
    }
}
