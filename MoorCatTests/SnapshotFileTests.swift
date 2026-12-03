import Foundation
import Testing
@testable import MoorCat

@Suite struct SnapshotFileTests {
    @Test func roundTripKeepsSearchResultsAndContactPages() throws {
        let original = Snapshot(directory: Sample.family, fetchedAt: Date(timeIntervalSinceReferenceDate: 812_345_678.25))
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
        }
        #expect(restored.directory.contactIDs == original.directory.contactIDs)
    }

    @Test func roundTripKeepsBirthdaysThumbnailsAndIncomingOrder() throws {
        let key = SnapshotKey(Sample.credentials)
        let restored = try SnapshotFile.open(
            try SnapshotFile.seal(Snapshot(directory: Sample.family, fetchedAt: .now), key: key), key: key
        ).directory

        let alice = try #require(restored.page(for: ContactID(rawValue: 1)))
        #expect(alice.person.birthday == PartialDate(meerkat: "1990-04-17"))
        #expect(alice.person.thumbnailJPEG == Data([0xFF, 0xD8, 0xFF, 0x00, 0x01]))
        #expect(alice.incoming.map(\.rowID) == [20, 21])
        #expect(alice.outgoing.map(\.other) == [
            .unlinked(name: "Theodore", birthday: PartialDate(meerkat: "--03-04")),
        ])
        #expect(restored.page(for: ContactID(rawValue: 2))?.person.birthday == PartialDate(meerkat: "--12-31"))
    }

    @Test func anotherKeyCannotOpenIt() throws {
        let sealed = try SnapshotFile.seal(Snapshot(directory: Sample.family, fetchedAt: .now),
                                           key: SnapshotKey(Sample.credentials))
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
        try await file.save(Snapshot(directory: Sample.family, fetchedAt: .now), key: key)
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
            data.replaceSubrange(6..<8, with: [0x00, 0x02])
            return data
        case .otherAccount:
            return try SnapshotFile.seal(Snapshot(directory: Sample.family, fetchedAt: .now),
                                         key: SnapshotKey(Sample.otherToken))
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

    static func temporaryFolder() -> URL {
        URL.temporaryDirectory.appending(path: "MoorCatTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// Alice's incoming rows come from Zed (row 20) before Bob (row 21): neither display order nor
    /// owner id order gives that, only the order of the rows themselves.
    static let family = Directory(
        people: [
            person(1, "Alice", birthday: "1990-04-17", thumbnail: Data([0xFF, 0xD8, 0xFF, 0x00, 0x01]),
                   emails: ["alice@example.org"], phones: ["+1 555 0100"]),
            person(2, "Bob", birthday: "--12-31"),
            person(3, "Zed", nickname: "Zoë"),
            person(4, "Anna", archived: true),
            person(5, "Anne"),
            person(5, "Annie"),
        ],
        rows: [
            row(10, owner: 1, "Child", name: "Theodore", birthday: "--03-04"),
            row(20, owner: 3, "Friend", linked: 1, name: "Alice"),
            row(21, owner: 2, "Spouse", linked: 1, name: "Alice", birthday: "1990-04-17"),
            row(22, owner: 2, "Child", linked: 99, name: "Gone", birthday: "2015-06-01"),
            row(23, owner: 4, "Sister", linked: 5, name: "Annie (old)"),
            row(23, owner: 4, "Sister", linked: 5, name: "Annie"),
        ]
    )

    static func person(
        _ raw: UInt, _ first: String, nickname: String = "", birthday: String = "",
        archived: Bool = false, thumbnail: Data? = nil, emails: [String] = [], phones: [String] = []
    ) -> Person {
        Person(id: ContactID(rawValue: raw), firstName: first, lastName: "Smith", nickname: nickname,
               birthday: PartialDate(meerkat: birthday), isArchived: archived, thumbnailJPEG: thumbnail,
               emails: emails, phones: phones)
    }

    static func row(
        _ rowID: UInt, owner: UInt, _ label: String, linked: UInt? = nil, name: String, birthday: String = ""
    ) -> RelationshipRow {
        RelationshipRow(id: rowID, owner: ContactID(rawValue: owner), label: label,
                        linked: linked.map { ContactID(rawValue: $0) }, name: name,
                        birthday: PartialDate(meerkat: birthday))
    }
}
