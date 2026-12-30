import CryptoKit
import Foundation
import Testing
@testable import MoorCat

@Suite struct SnapshotFileTests {
    @Test func roundTripKeepsSearchResultsAndContactPages() throws {
        let original = Sample.snapshot(fetchedAt: Date(timeIntervalSinceReferenceDate: 812_345_678.25))
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(try SnapshotFile.seal(original, key: key), key: key)

        #expect(restored.fetchedAt == original.fetchedAt)
        for query in ["", "smith", "theo", "ann", "example.org", "555", "zoë"] {
            #expect(restored.directory.search(query) == original.directory.search(query), "query \(query)")
        }
        for id in original.directory.contactIDs {
            let before = try #require(original.directory.page(for: id))
            let after = try #require(restored.directory.page(for: id))
            #expect(after.person == before.person)
            #expect(after.outgoing == before.outgoing)
            #expect(after.incoming == before.incoming)
            #expect(after.activities == before.activities)
            #expect(after.gifts == before.gifts)
        }
        #expect(restored.directory.contactIDs == original.directory.contactIDs)
    }

    @Test func roundTripKeepsBirthdaysThumbnailsAndIncomingOrder() throws {
        let key = SnapshotKey(Sample.credentials)
        let restored = try SnapshotFile.open(
            try SnapshotFile.seal(Sample.snapshot(), key: key), key: key
        ).directory

        let alice = try #require(restored.page(for: ContactID(rawValue: 1)))
        #expect(alice.person.birthday == PartialDate(meerkat: "1990-04-17"))
        #expect(alice.person.thumbnail == .inline(Data([0xFF, 0xD8, 0xFF, 0x00, 0x01])))
        #expect(alice.incoming.map(\.rowID) == [20, 21])
        #expect(alice.outgoing.map(\.other) == [
            .unlinked(name: "Theodore", birthday: PartialDate(meerkat: "--03-04"), gender: "male"),
        ])
        #expect(restored.circles == ["Book Club", "Family"])
        #expect(restored.page(for: ContactID(rawValue: 2))?.person.circles == ["Family", "Book Club"])
        #expect(restored.page(for: ContactID(rawValue: 2))?.person.birthday == PartialDate(meerkat: "--12-31"))
    }

    @Test func roundTripKeepsEveryKindOfThumbnail() throws {
        func ref(_ id: UInt) throws -> ThumbnailRef {
            try #require(ThumbnailRef(contact: ContactID(rawValue: id), version: "v\(id)"))
        }
        let thumbnails: [UInt: Thumbnail] = [
            1: .none, 2: .inline(Fixture.jpeg(2)), 3: .fetched(try ref(3), Fixture.jpeg(3)),
            4: .pending(try ref(4), stale: nil), 5: .pending(try ref(5), stale: Fixture.jpeg(5)),
        ]
        let people = thumbnails.map { id, thumbnail in
            var person = Sample.person(id, "P\(id)")
            person.thumbnail = thumbnail
            return person
        }
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(
            try SnapshotFile.seal(Sample.snapshot(Directory(people: people, rows: [])), key: key), key: key
        ).directory

        for (id, thumbnail) in thumbnails {
            #expect(restored.person(ContactID(rawValue: id))?.thumbnail == thumbnail)
        }
    }

    @Test func roundTripKeepsContactDetailsAndFieldSettings() throws {
        let ada = Person(id: ContactID(rawValue: 7), firstName: "Ada", lastName: "Lovelace", nickname: "",
                         birthday: nil, isArchived: false, thumbnail: .none, photo: nil,
                         details: Sample.fullDetails)
        let settings = FieldSettings(enabled: [.phones, .role, .isDeceased, .note],
                                     customFieldNames: ["Shirt size", "Allergies"], hidesEmpty: true, on: .v2, hiding: [.employmentHistory],
                                     me: ContactID(rawValue: 7),
                                     birthdays: .except(try #require(CircleNames(["Work", "Book Club"]))))
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(
            try SnapshotFile.seal(Sample.snapshot(Directory(people: [ada], rows: []), settings: settings), key: key),
            key: key
        )

        #expect(restored.fieldSettings == settings)
        #expect(restored.directory.page(for: ada.id)?.person.details == Sample.fullDetails)
    }

    @Test func roundTripKeepsRelationshipDates() throws {
        let periods = [("2010", "2018-06"), ("2018-06-05", ""), ("", "someday"), ("", "")]
            .map { Period(meerkatStart: $0, end: $1) }
        let rows = periods.enumerated().map { index, period in
            RelationshipRow(id: UInt(index), owner: ContactID(rawValue: 1), label: "Friend", linked: nil, name: "Kim",
                            birthday: nil, period: period)
        }
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(
            try SnapshotFile.seal(Sample.snapshot(Directory(people: [Sample.person(1, "Alice")], rows: rows)), key: key), key: key)

        #expect(restored.directory.rows.map(\.period) == periods)
    }

    @Test func roundTripKeepsTheJournal() throws {
        let journal = Journal([
            Note(id: 70, date: Date(timeIntervalSince1970: 1_796_157_657.746), content: "Walked to the moor.\n\nRain."),
            Note(id: 71, date: Date(timeIntervalSince1970: 1_731_160_800), content: "Zoë's café"),
        ])
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(try SnapshotFile.seal(Sample.snapshot(journal: journal), key: key), key: key)

        #expect(restored.journal == journal)
    }

    @Test func roundTripKeepsActivitiesAndTheirParticipants() throws {
        let key = SnapshotKey(Sample.credentials)
        let restored = try SnapshotFile.open(try SnapshotFile.seal(Sample.snapshot(), key: key), key: key).directory

        let alice = try #require(restored.page(for: ContactID(rawValue: 1))).activities
        #expect(alice.map(\.id) == [31, 30])
        #expect(alice[0].activity == Sample.family.activities[0])
        #expect(alice[0].people.map(\.firstName) == ["Anna", "Bob"])
        #expect(alice[1].people.isEmpty)
        #expect(restored.activities == Sample.family.activities)
    }

    @Test func roundTripKeepsAnActivityWithNoParticipants() throws {
        let alone = Activity(id: 40, title: "Museum", date: Date(timeIntervalSince1970: 1_796_157_600),
                             endDate: Date(timeIntervalSince1970: 1_796_256_000), location: "Boston", description: "",
                             participants: [])
        let directory = Directory(people: [Sample.person(1, "Alice")], rows: [], activities: [alone])
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(try SnapshotFile.seal(Sample.snapshot(directory), key: key), key: key)

        #expect(restored.directory.activities == [alone])
    }

    @Test func roundTripKeepsGiftsAndTheirContacts() throws {
        let (alice, bob) = (ContactID(rawValue: 1), ContactID(rawValue: 2))
        let gifts = [
            Gift(id: 50, title: "Tea", description: "Green,\nno \"dust\"", url: "example.org/tea", status: .given,
                 date: .month(year: 2026, month: 6), contacts: [alice, bob]),
            Gift(id: 51, title: "Boat", description: "", url: "", status: .other("wished"), date: nil, contacts: [bob]),
        ]
        let directory = Directory(people: [Sample.person(1, "Alice"), Sample.person(2, "Bob")], rows: [], gifts: gifts)
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(try SnapshotFile.seal(Sample.snapshot(directory), key: key), key: key)

        #expect(restored.directory.gifts == gifts)
        #expect(restored.directory.page(for: bob)?.gifts.map(\.id) == [50, 51])
    }

    @Test func photoRefRoundTripsThroughTheSealedFile() throws {
        let people = [Sample.person(1, "Alice", photo: "a1b2_photo.jpg"), Sample.person(2, "Bob")]
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(
            try SnapshotFile.seal(Sample.snapshot(Directory(people: people, rows: [])), key: key), key: key
        ).directory

        #expect(restored.page(for: ContactID(rawValue: 1))?.person.photo == PhotoRef(meerkat: "a1b2_photo.jpg"))
        let bob = try #require(restored.page(for: ContactID(rawValue: 2)))
        #expect(bob.person.photo == nil)
    }

    @Test func imagesOfNotesAndActivitiesRoundTripAndAreNamed() throws {
        func ref(_ name: String) -> PhotoRef { PhotoRef(meerkat: name)! }
        let day = Date(timeIntervalSince1970: 1_796_157_600)
        var alice = Sample.person(1, "Alice", photo: "a_photo.jpg")
        alice.details.notes = ContactNotes([
            Note(id: 7, date: day, content: "Boat", image: ref("n7_image.jpg")), Note(id: 8, date: day, content: "Tea"),
        ])
        let walk = Activity(id: 7, title: "Walk", date: day, endDate: nil, location: "", description: "",
                            participants: [], image: ref("a7_image.jpg"))
        let original = Sample.snapshot(Directory(people: [alice], rows: [], activities: [walk]),
                                       journal: Journal([Note(id: 9, date: day, content: "Rain", image: ref("n9_image.jpg"))]))
        let key = SnapshotKey(Sample.credentials)

        let restored = try SnapshotFile.open(try SnapshotFile.seal(original, key: key), key: key)

        #expect(restored.directory.people == [alice])
        #expect(restored.directory.activities == [walk])
        #expect(restored.journal == original.journal)
        #expect(restored.photoKeys == [
            .contact(alice.id, ref("a_photo.jpg")), .item(.note(7), ref("n7_image.jpg")),
            .item(.note(9), ref("n9_image.jpg")), .item(.activity(7), ref("a7_image.jpg")),
        ])
    }

    @Test(arguments: [UInt8(1), 2, 3, 4, 5, 6, 7, 18])
    func olderVersionFileLoadsAsNoCacheAndIsRemoved(_ version: UInt8) async throws {
        let key = Sample.credentials.derivedKey(info: "moorcat.snapshot.v1")
        let current = try SnapshotFile.seal(Sample.snapshot(), key: SnapshotKey(Sample.credentials))
        let currentHeader = current.prefix(8)
        let plaintext = try AES.GCM.open(try AES.GCM.SealedBox(combined: current.dropFirst(8)), using: key,
                                         authenticating: currentHeader)
        let oldHeader = Data("MCSNAP".utf8) + Data([0x00, version])
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: oldHeader)
        let file = SnapshotFile(folder: Sample.temporaryFolder())
        try FileManager.default.createDirectory(at: file.folder, withIntermediateDirectories: true)
        try (oldHeader + (try #require(box.combined))).write(to: file.url)

        #expect(await file.load(key: SnapshotKey(Sample.credentials)) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.url.path()))
    }

    @Test func anotherKeyCannotOpenIt() throws {
        let sealed = try SnapshotFile.seal(Sample.snapshot(), key: SnapshotKey(Sample.credentials))
        for other in [Sample.otherServer, Sample.otherToken] {
            #expect(throws: (any Error).self) { try SnapshotFile.open(sealed, key: SnapshotKey(other)) }
        }
    }

    @Test func keyNeverPrintsItsBytes() {
        func printed(_ key: SnapshotKey) -> [String] {
            var dumped = ""
            dump(key, to: &dumped)
            return [String(describing: key), String(reflecting: key), "\(key)", dumped]
        }
        #expect(printed(SnapshotKey(Sample.credentials)) == printed(SnapshotKey(Sample.otherToken)))
    }

    @Test(arguments: Damage.allCases)
    func damagedFileLoadsAsNoCacheAndIsRemoved(_ damage: Damage) async throws {
        let file = SnapshotFile(folder: Sample.temporaryFolder())
        let key = SnapshotKey(Sample.credentials)
        try await file.save(Sample.snapshot(), key: key)
        let valid = try Data(contentsOf: file.url)
        try damage.apply(to: valid).write(to: file.url)

        #expect(await file.load(key: key) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.url.path()))
    }

    @Test func missingFileLoadsAsNoCache() async {
        #expect(await SnapshotFile(folder: Sample.temporaryFolder()).load(key: SnapshotKey(Sample.credentials)) == nil)
    }
}

enum Damage: CaseIterable, Sendable {
    case empty, garbage, headerOnly, truncated, flippedByte, otherFormatVersion, otherAccount

    func apply(to valid: Data) throws -> Data {
        switch self {
        case .empty: return Data()
        case .garbage: return Data("not a snapshot".utf8)
        case .headerOnly: return valid.prefix(8)
        case .truncated: return valid.dropLast(1)
        case .flippedByte:
            var data = valid
            data[data.count / 2] ^= 0x01
            return data
        case .otherFormatVersion:
            var data = valid
            data.replaceSubrange(6..<8, with: [0x00, 0x08])
            return data
        case .otherAccount:
            return try SnapshotFile.seal(Sample.snapshot(), key: SnapshotKey(Sample.otherToken))
        }
    }
}

enum Sample {
    static let credentials = Credentials(server: ServerURL(userInput: "crm.example.org")!,
                                         token: APIToken(userInput: "meerkat_SAMPLE0123456789")!)
    static let otherServer = Credentials(server: ServerURL(userInput: "crm.example.net")!,
                                         token: credentials.token)
    static let otherToken = Credentials(server: credentials.server,
                                        token: APIToken(userInput: "meerkat_OTHER0123456789")!)

    static let fullDetails = ContactDetails(
        emails: [LabeledValue(label: "home", value: "ada@example.org")],
        phones: [LabeledValue(label: "cell", value: "+44 20 7946 0000")],
        addresses: [PostalAddress(label: "work", street: "1 Main St", city: "London", region: "",
                                  postal: "N1 9GU", country: "UK")],
        urls: [LabeledValue(label: "", value: "https://example.org/ada")],
        impps: [LabeledValue(label: "matrix", value: "@ada:example.org")],
        prefix: "Countess", middleName: "King", suffix: "FRS", organization: "Analytical Society",
        department: "Notes", jobTitle: "Mathematician", role: "Author", workInformation: "Note G",
        gender: "female", pronouns: "she/her", anniversary: PartialDate(meerkat: "--07-08"), isDeceased: true,
        deceasedDate: PartialDate(meerkat: "1852-11-27"), howWeMet: "Babbage's salon",
        foodPreference: "Tea", contactInformation: "By post", note: "Signs as A.A.L.", customFields: ["Shirt size": "S"],
        employment: EmploymentHistory([
            Job(id: 41, organization: "Analytical Society", department: "Notes", jobTitle: "Mathematician",
                role: "Author", start: .month(year: 1842, month: 10), end: .current, notes: "Note G"),
            Job(id: 40, organization: "Babbage & Co", department: "", jobTitle: "", role: "", start: nil,
                end: .ended(nil), notes: ""),
            Job(id: 42, organization: "", department: "", jobTitle: "Tutor", role: "",
                start: .day(year: 1833, month: 6, day: 5), end: .ended(.year(1835)), notes: ""),
        ]),
        notes: ContactNotes([
            Note(id: 51, date: Date(timeIntervalSince1970: 1_796_157_657.746), content: "Met at the salon.\n\nAsk about Note G."),
            Note(id: 52, date: Date(timeIntervalSince1970: 1_731_160_800), content: "Tea"),
        ]),
        reminders: ContactReminders([
            Reminder(id: 61, message: "Send a card", remindAt: Date(timeIntervalSince1970: 1_796_428_800),
                     recurrence: .yearly, byMail: true, reoccursFromCompletion: true),
            Reminder(id: 60, message: "Ask about the Engine", remindAt: Date(timeIntervalSince1970: 1_796_428_800),
                     recurrence: .other("fortnightly")),
            Reminder(id: 62, message: "Tea", remindAt: Date(timeIntervalSince1970: 1_764_547_200), recurrence: .once),
        ]),
        lifeEvents: ContactLifeEvents([
            LifeEvent(id: 70, type: "Wedding", date: PartialDate(meerkat: "1835-07-08"), note: "To William,\nat home"),
            LifeEvent(id: 71, type: "Anniversary", date: PartialDate(meerkat: "--07-08"), note: ""),
            LifeEvent(id: 72, type: "First met", date: nil, note: ""),
        ])
    )

    static func snapshot(_ directory: Directory = family, journal: Journal = .empty,
                         settings: FieldSettings = .default, fetchedAt: Date = .now) -> Snapshot {
        Snapshot(directory: directory, journal: journal, fieldSettings: settings, fetchedAt: fetchedAt)
    }

    static func temporaryFolder() -> URL {
        URL.temporaryDirectory.appending(path: "MoorCatTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// Alice's incoming rows come from Zed (row 20) before Bob (row 21): neither display order nor
    /// owner id order gives that, only the order of the rows themselves.
    static let family = Directory(
        people: [
            person(1, "Alice", birthday: "1990-04-17", thumbnail: Data([0xFF, 0xD8, 0xFF, 0x00, 0x01]),
                   emails: ["alice@example.org"], phones: ["+1 555 0100"]),
            person(2, "Bob", birthday: "--12-31", gender: "male", circles: ["Family", "Book Club"]),
            person(3, "Zed", nickname: "Zoë", circles: ["Book Club"]),
            person(4, "Anna", archived: true),
            person(5, "Anne"),
            person(5, "Annie"),
        ],
        rows: [
            row(10, owner: 1, "Child", name: "Theodore", birthday: "--03-04", gender: "male"),
            row(20, owner: 3, "Friend", linked: 1, name: "Alice"),
            row(21, owner: 2, "Spouse", linked: 1, name: "Alice", birthday: "1990-04-17"),
            row(22, owner: 2, "Child", linked: 99, name: "Gone", birthday: "2015-06-01"),
            row(23, owner: 4, "Sister", linked: 5, name: "Annie (old)"),
            row(23, owner: 4, "Sister", linked: 5, name: "Annie"),
        ],
        activities: [
            Activity(id: 30, title: "Walk", date: Date(timeIntervalSince1970: 1_731_110_400), location: "",
                     description: "", participants: [ContactID(rawValue: 1)]),
            Activity(id: 31, title: "Dinner", date: Date(timeIntervalSince1970: 1_796_157_657.746),
                     location: "Luigi's", description: "Birthday dinner.\n\nBring a card.",
                     participants: [ContactID(rawValue: 1), ContactID(rawValue: 2), ContactID(rawValue: 4)]),
        ]
    )

    static func person(
        _ raw: UInt, _ first: String, nickname: String = "", birthday: String = "",
        archived: Bool = false, thumbnail: Data? = nil, photo: String = "", emails: [String] = [],
        phones: [String] = [], gender: String = "", circles: [String] = []
    ) -> Person {
        Person(id: ContactID(rawValue: raw), firstName: first, lastName: "Smith", nickname: nickname,
               birthday: PartialDate(meerkat: birthday), isArchived: archived, thumbnail: thumbnail.map(Thumbnail.inline) ?? .none,
               photo: PhotoRef(meerkat: photo),
               details: ContactDetails(emails: emails.map { LabeledValue(label: "", value: $0) },
                                       phones: phones.map { LabeledValue(label: "", value: $0) }, gender: gender),
               circles: circles)
    }

    static func row(
        _ rowID: UInt, owner: UInt, _ label: String, linked: UInt? = nil, name: String, birthday: String = "",
        gender: String = ""
    ) -> RelationshipRow {
        RelationshipRow(id: rowID, owner: ContactID(rawValue: owner), label: label,
                        linked: linked.map { ContactID(rawValue: $0) }, name: name,
                        birthday: PartialDate(meerkat: birthday), gender: gender)
    }
}
