import CryptoKit
import Foundation

/// Seals one account's snapshot file. Derived from the credentials when needed and never stored,
/// so once the Keychain item is gone no file from that account can be opened.
struct SnapshotKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    fileprivate let key: SymmetricKey

    init(_ credentials: Credentials) {
        key = credentials.derivedKey(info: "moorcat.snapshot.v1")
    }

    var description: String { "SnapshotKey(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// The saved copy of the last downloaded snapshot. A file `load` can't open (missing, damaged,
/// another format version, another account's key) is no cache: `load` returns nil and removes it.
struct SnapshotFile: Sendable {
    let folder: URL

    /// Application Support, not Caches: iOS purges Caches under storage pressure, and this copy
    /// exists for the day the network is gone.
    static let defaultFolder = URL.applicationSupportDirectory.appending(path: "Snapshot", directoryHint: .isDirectory)

    var url: URL { folder.appending(path: "directory.sealed") }

    func load(key: SnapshotKey) async -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let snapshot = try? Self.open(data, key: key) else {
            remove()
            return nil
        }
        return snapshot
    }

    func save(_ snapshot: Snapshot, key: SnapshotKey) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Flag the folder, not the file: the atomic write replaces the file and drops its flags.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try Self.seal(snapshot, key: key).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    // File: header, then the AES-GCM combined box (nonce, ciphertext, tag) of a binary plist.
    // The header is the authenticated data, so an edited header fails like any other damage.
    // Bump the version when a Stored type changes shape (convention, not enforced: a new optional
    // field would read old files without complaint).
    private static let formatVersion: UInt16 = 19
    private static let header = Data("MCSNAP".utf8) + withUnsafeBytes(of: formatVersion.bigEndian) { Data($0) }

    static func seal(_ snapshot: Snapshot, key: SnapshotKey) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let plaintext = try encoder.encode(StoredSnapshot(snapshot))
        guard let box = try AES.GCM.seal(plaintext, using: key.key, authenticating: header).combined else {
            throw SnapshotFormatError()
        }
        return header + box
    }

    static func open(_ data: Data, key: SnapshotKey) throws -> Snapshot {
        guard data.starts(with: header) else { throw SnapshotFormatError() }
        let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(header.count)))
        let plaintext = try AES.GCM.open(box, using: key.key, authenticating: header)
        return try PropertyListDecoder().decode(StoredSnapshot.self, from: plaintext).snapshot()
    }
}

private struct SnapshotFormatError: Error {}

private struct StoredSnapshot: Codable {
    let fetchedAt: Date
    let people: [StoredPerson]
    let rows: [StoredRow]
    let activities: [StoredActivity]
    let gifts: [StoredGift]
    let journal: [StoredNote]
    let enabledFields: [String]
    let customFieldNames: [String]
    let hidesEmptyFields: Bool
    let release: Int
    let hiddenTabs: [String]
    let selfContact: UInt?
    let birthdayFilterMode: String
    let birthdayFilterCircles: [String]

    init(_ snapshot: Snapshot) {
        fetchedAt = snapshot.fetchedAt
        people = snapshot.directory.people.map(StoredPerson.init)
        rows = snapshot.directory.rows.map(StoredRow.init)
        activities = snapshot.directory.activities.map(StoredActivity.init)
        gifts = snapshot.directory.gifts.map(StoredGift.init)
        journal = snapshot.journal.notes.map(StoredNote.init)
        enabledFields = snapshot.fieldSettings.enabled.map(\.rawValue).sorted()
        customFieldNames = snapshot.fieldSettings.customFieldNames
        hidesEmptyFields = snapshot.fieldSettings.hidesEmpty
        release = snapshot.fieldSettings.release.rawValue
        hiddenTabs = snapshot.fieldSettings.hiddenTabs.map(\.rawValue).sorted()
        selfContact = snapshot.fieldSettings.selfContact?.rawValue
        birthdayFilterMode = snapshot.fieldSettings.birthdayFilter.meerkatMode
        birthdayFilterCircles = snapshot.fieldSettings.birthdayFilter.circles
    }

    func snapshot() throws -> Snapshot {
        let directory = Directory(people: try people.map { try $0.person() }, rows: try rows.map { try $0.row() },
                                  activities: try activities.map { try $0.activity() }, gifts: try gifts.map { try $0.gift() })
        let enabled = try enabledFields.map { key in
            guard let field = ContactField(rawValue: key) else { throw SnapshotFormatError() }
            return field
        }
        let hiddenTabs = try hiddenTabs.map { key in
            guard let tab = ContactTab(rawValue: key) else { throw SnapshotFormatError() }
            return tab
        }
        guard let release = MeerkatRelease(rawValue: release) else { throw SnapshotFormatError() }
        return Snapshot(directory: directory, journal: Journal(try journal.map { try $0.note() }),
                        fieldSettings: FieldSettings(release: release, enabled: Set(enabled),
                                                     customFieldNames: customFieldNames, hidesEmpty: hidesEmptyFields,
                                                     hiddenTabs: Set(hiddenTabs),
                                                     selfContact: selfContact.map { ContactID(rawValue: $0) },
                                                     birthdayFilter: BirthdayFilter(meerkatMode: birthdayFilterMode,
                                                                                    circles: birthdayFilterCircles)),
                        fetchedAt: fetchedAt)
    }
}

private struct StoredPerson: Codable {
    let id: UInt
    let firstName: String
    let lastName: String
    let nickname: String
    let birthday: String?
    let isArchived: Bool
    let thumbnail: StoredThumbnail
    let photo: String?
    let details: StoredDetails
    let circles: [String]

    init(_ person: Person) {
        id = person.id.rawValue
        firstName = person.firstName
        lastName = person.lastName
        nickname = person.nickname
        birthday = person.birthday?.meerkatString
        isArchived = person.isArchived
        thumbnail = StoredThumbnail(person.thumbnail)
        photo = person.photo?.serverName
        details = StoredDetails(person.details)
        circles = person.circles
    }

    func person() throws -> Person {
        let contact = ContactID(rawValue: id)
        return Person(id: contact, firstName: firstName, lastName: lastName, nickname: nickname,
                      birthday: try parse(birthday), isArchived: isArchived, thumbnail: try thumbnail.thumbnail(of: contact),
                      photo: try parsePhotoRef(photo), details: try details.details(), circles: circles)
    }
}

/// A remote thumbnail keeps only its version: the contact is the person's own id.
private enum StoredThumbnail: Codable {
    case none
    case inline(Data)
    case fetched(version: String, jpeg: Data)
    case pending(version: String, stale: Data?)

    init(_ thumbnail: Thumbnail) {
        self = switch thumbnail {
        case .none: .none
        case .inline(let data): .inline(data)
        case .fetched(let ref, let data): .fetched(version: ref.version, jpeg: data)
        case .pending(let ref, let stale): .pending(version: ref.version, stale: stale)
        }
    }

    func thumbnail(of contact: ContactID) throws -> Thumbnail {
        func ref(_ version: String) throws -> ThumbnailRef {
            guard let ref = ThumbnailRef(contact: contact, version: version) else { throw SnapshotFormatError() }
            return ref
        }
        return switch self {
        case .none: Thumbnail.none
        case .inline(let data): .inline(data)
        case .fetched(let version, let data): .fetched(try ref(version), data)
        case .pending(let version, let stale): .pending(try ref(version), stale: stale)
        }
    }
}

private struct StoredDetails: Codable {
    struct Value: Codable {
        let label: String
        let value: String
    }

    struct Address: Codable {
        let label, street, city, region, postal, country: String
    }

    let emails, phones, urls, impps: [Value]
    let addresses: [Address]
    let prefix, middleName, suffix, organization, department, jobTitle, role, workInformation, gender, pronouns: String
    let anniversary: String?
    let isDeceased: Bool
    let deceasedDate: String?
    let howWeMet, foodPreference, contactInformation, note: String
    let customFields: [String: String]
    let employment: [StoredJob]
    let notes: [StoredNote]
    let reminders: [StoredReminder]
    let lifeEvents: [StoredLifeEvent]

    init(_ d: ContactDetails) {
        func values(_ list: [LabeledValue]) -> [Value] { list.map { Value(label: $0.label, value: $0.value) } }
        emails = values(d.emails)
        phones = values(d.phones)
        urls = values(d.urls)
        impps = values(d.impps)
        addresses = d.addresses.map {
            Address(label: $0.label, street: $0.street, city: $0.city, region: $0.region, postal: $0.postal,
                    country: $0.country)
        }
        prefix = d.prefix
        middleName = d.middleName
        suffix = d.suffix
        organization = d.organization
        department = d.department
        jobTitle = d.jobTitle
        role = d.role
        workInformation = d.workInformation
        gender = d.gender
        pronouns = d.pronouns
        anniversary = d.anniversary?.meerkatString
        isDeceased = d.isDeceased
        deceasedDate = d.deceasedDate?.meerkatString
        howWeMet = d.howWeMet
        foodPreference = d.foodPreference
        contactInformation = d.contactInformation
        note = d.note
        customFields = d.customFields
        employment = d.employment.jobs.map(StoredJob.init)
        notes = d.notes.notes.map(StoredNote.init)
        reminders = d.reminders.reminders.map(StoredReminder.init)
        lifeEvents = d.lifeEvents.events.map(StoredLifeEvent.init)
    }

    func details() throws -> ContactDetails {
        func values(_ list: [Value]) -> [LabeledValue] { list.map { LabeledValue(label: $0.label, value: $0.value) } }
        return ContactDetails(
            emails: values(emails), phones: values(phones),
            addresses: addresses.map {
                PostalAddress(label: $0.label, street: $0.street, city: $0.city, region: $0.region,
                              postal: $0.postal, country: $0.country)
            },
            urls: values(urls), impps: values(impps),
            prefix: prefix, middleName: middleName, suffix: suffix, organization: organization,
            department: department, jobTitle: jobTitle, role: role, workInformation: workInformation,
            gender: gender, pronouns: pronouns, anniversary: try parse(anniversary), isDeceased: isDeceased,
            deceasedDate: try parse(deceasedDate), howWeMet: howWeMet, foodPreference: foodPreference,
            contactInformation: contactInformation, note: note, customFields: customFields,
            employment: EmploymentHistory(try employment.map { try $0.job() }),
            notes: ContactNotes(try notes.map { try $0.note() }),
            reminders: ContactReminders(reminders.map { $0.reminder() }),
            lifeEvents: ContactLifeEvents(try lifeEvents.map { try $0.event() })
        )
    }
}

private struct StoredJob: Codable {
    let id: UInt
    let organization, department, jobTitle, role, notes: String
    let start: String?
    let end: StoredPeriodEnd

    init(_ job: Job) {
        id = job.id
        organization = job.organization
        department = job.department
        jobTitle = job.jobTitle
        role = job.role
        notes = job.notes
        start = job.start?.meerkatString
        end = StoredPeriodEnd(job.end)
    }

    func job() throws -> Job {
        Job(id: id, organization: organization, department: department, jobTitle: jobTitle, role: role,
            start: try parsePeriodDate(start), end: try end.end(), notes: notes)
    }
}

private enum StoredPeriodEnd: Codable {
    case current
    case ended(String?)

    init(_ end: PeriodEnd) {
        self = switch end {
        case .current: .current
        case .ended(let date): .ended(date?.meerkatString)
        }
    }

    func end() throws -> PeriodEnd {
        switch self {
        case .current: .current
        case .ended(let date): .ended(try parsePeriodDate(date))
        }
    }
}

private struct StoredNote: Codable {
    let id: UInt
    let date: Date
    let content: String
    let image: String?

    init(_ note: Note) {
        id = note.id
        date = note.date
        content = note.content
        image = note.image?.serverName
    }

    func note() throws -> Note {
        Note(id: id, date: date, content: content, image: try parsePhotoRef(image))
    }
}

/// The recurrence is stored as Meerkat's string, so a value Moor Cat doesn't know survives.
private struct StoredReminder: Codable {
    let id: UInt
    let message: String
    let remindAt: Date
    let recurrence: String
    let byMail: Bool
    let reoccursFromCompletion: Bool

    init(_ reminder: Reminder) {
        id = reminder.id
        message = reminder.message
        remindAt = reminder.remindAt
        recurrence = reminder.recurrence.meerkatValue
        byMail = reminder.byMail
        reoccursFromCompletion = reminder.reoccursFromCompletion
    }

    func reminder() -> Reminder {
        Reminder(id: id, message: message, remindAt: remindAt, recurrence: Recurrence(meerkat: recurrence),
                 byMail: byMail, reoccursFromCompletion: reoccursFromCompletion)
    }
}

private struct StoredLifeEvent: Codable {
    let id: UInt
    let type, note: String
    let date: String?

    init(_ event: LifeEvent) {
        id = event.id
        type = event.type
        note = event.note
        date = event.date?.meerkatString
    }

    func event() throws -> LifeEvent {
        LifeEvent(id: id, type: type, date: try parse(date), note: note)
    }
}

private struct StoredActivity: Codable {
    let id: UInt
    let title, location, description: String
    let date: Date
    let endDate: Date?
    let participants: [UInt]
    let image: String?

    init(_ activity: Activity) {
        id = activity.id
        title = activity.title
        location = activity.location
        description = activity.description
        date = activity.date
        endDate = activity.endDate
        participants = activity.participants.map(\.rawValue).sorted()
        image = activity.image?.serverName
    }

    func activity() throws -> Activity {
        Activity(id: id, title: title, date: date, endDate: endDate, location: location, description: description,
                 participants: Set(participants.map { ContactID(rawValue: $0) }), image: try parsePhotoRef(image))
    }
}

/// The status is stored as Meerkat's string, so a value Moor Cat doesn't know survives.
private struct StoredGift: Codable {
    let id: UInt
    let title, description, url, status: String
    let date: String?
    let contacts: [UInt]

    init(_ gift: Gift) {
        id = gift.id
        title = gift.title
        description = gift.description
        url = gift.url
        status = gift.status.meerkatValue
        date = gift.date?.meerkatString
        contacts = gift.contacts.map(\.rawValue).sorted()
    }

    func gift() throws -> Gift {
        Gift(id: id, title: title, description: description, url: url, status: GiftStatus(meerkat: status),
             date: try parsePeriodDate(date), contacts: Set(contacts.map { ContactID(rawValue: $0) }))
    }
}

private struct StoredRow: Codable {
    let id: UInt
    let owner: UInt
    let label: String
    let linked: UInt?
    let name: String
    let birthday: String?
    let gender: String
    let start: String?
    let end: StoredPeriodEnd

    init(_ row: RelationshipRow) {
        id = row.id
        owner = row.owner.rawValue
        label = row.label
        linked = row.linked?.rawValue
        name = row.name
        birthday = row.birthday?.meerkatString
        gender = row.gender
        start = row.period.start?.meerkatString
        end = StoredPeriodEnd(row.period.end)
    }

    func row() throws -> RelationshipRow {
        RelationshipRow(id: id, owner: ContactID(rawValue: owner), label: label,
                        linked: linked.map { ContactID(rawValue: $0) }, name: name, birthday: try parse(birthday),
                        gender: gender, period: Period(start: try parsePeriodDate(start), end: try end.end()))
    }
}

/// Dates go back through `init?(meerkat:)`, so the file can't hold a date the app couldn't.
private func parse(_ stored: String?) throws -> PartialDate? {
    guard let stored else { return nil }
    guard let date = PartialDate(meerkat: stored) else { throw SnapshotFormatError() }
    return date
}

private func parsePhotoRef(_ stored: String?) throws -> PhotoRef? {
    guard let stored else { return nil }
    guard let ref = PhotoRef(meerkat: stored) else { throw SnapshotFormatError() }
    return ref
}

private func parsePeriodDate(_ stored: String?) throws -> PeriodDate? {
    guard let stored else { return nil }
    guard let date = PeriodDate(meerkat: stored) else { throw SnapshotFormatError() }
    return date
}
