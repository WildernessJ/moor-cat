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
    private static let formatVersion: UInt16 = 1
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

    init(_ snapshot: Snapshot) {
        fetchedAt = snapshot.fetchedAt
        people = snapshot.directory.people.map(StoredPerson.init)
        rows = snapshot.directory.rows.map(StoredRow.init)
    }

    func snapshot() throws -> Snapshot {
        let directory = Directory(people: try people.map { try $0.person() }, rows: try rows.map { try $0.row() })
        return Snapshot(directory: directory, fetchedAt: fetchedAt)
    }
}

private struct StoredPerson: Codable {
    let id: UInt
    let firstName: String
    let lastName: String
    let nickname: String
    let birthday: String?
    let isArchived: Bool
    let thumbnailJPEG: Data?
    let emails: [String]
    let phones: [String]

    init(_ person: Person) {
        id = person.id.rawValue
        firstName = person.firstName
        lastName = person.lastName
        nickname = person.nickname
        birthday = person.birthday?.meerkatString
        isArchived = person.isArchived
        thumbnailJPEG = person.thumbnailJPEG
        emails = person.emails
        phones = person.phones
    }

    func person() throws -> Person {
        Person(id: ContactID(rawValue: id), firstName: firstName, lastName: lastName, nickname: nickname,
               birthday: try parse(birthday), isArchived: isArchived, thumbnailJPEG: thumbnailJPEG,
               emails: emails, phones: phones)
    }
}

private struct StoredRow: Codable {
    let id: UInt
    let owner: UInt
    let label: String
    let linked: UInt?
    let name: String
    let birthday: String?

    init(_ row: RelationshipRow) {
        id = row.id
        owner = row.owner.rawValue
        label = row.label
        linked = row.linked?.rawValue
        name = row.name
        birthday = row.birthday?.meerkatString
    }

    func row() throws -> RelationshipRow {
        RelationshipRow(id: id, owner: ContactID(rawValue: owner), label: label,
                        linked: linked.map { ContactID(rawValue: $0) }, name: name, birthday: try parse(birthday))
    }
}

/// Birthdays go back through `init?(meerkat:)`, so the file can't hold a date the app couldn't.
private func parse(_ birthday: String?) throws -> PartialDate? {
    guard let birthday else { return nil }
    guard let date = PartialDate(meerkat: birthday) else { throw SnapshotFormatError() }
    return date
}
