import CryptoKit
import Foundation

/// Holds the key of the widgets' file. The app writes it and the widget extension reads it.
protocol WidgetKeyStore: Sendable {
    func load() throws -> SymmetricKey?
    func save(_ key: SymmetricKey) throws
    func delete() throws
}

struct KeychainWidgetKeyStore: WidgetKeyStore {
    let accessGroup: String
    var service = "org.holdy.moorcat.widgets"

    private var item: KeychainItem { KeychainItem(service: service, accessGroup: accessGroup) }

    func load() throws -> SymmetricKey? { try item.load().map(SymmetricKey.init(data:)) }
    func save(_ key: SymmetricKey) throws { try item.save(key.withUnsafeBytes { Data($0) }) }
    func delete() throws { try item.delete() }
}

/// The sealed digest in the App Group and its key (ADR-0022).
struct WidgetDigestStore: Sendable {
    let folder: URL
    let keys: any WidgetKeyStore

    /// Nil when this build has no App Group: an unsigned build has no entitlements.
    static let shared: WidgetDigestStore? = {
        // An app group's name also works as a Keychain access group.
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MoorCatAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return WidgetDigestStore(folder: container.appending(path: "Widgets", directoryHint: .isDirectory),
                                 keys: KeychainWidgetKeyStore(accessGroup: group))
    }()

    var url: URL { folder.appending(path: "digest.sealed") }

    func write(_ digest: WidgetDigest, key: SymmetricKey) throws {
        try keys.save(key)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Flag the folder, not the file: the atomic write replaces the file and drops its flags.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        // Weaker than the snapshot's protection: iOS also asks for a timeline while the phone is locked.
        try Self.seal(digest, key: key)
            .write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Nil when there is no digest: none written, or a key or file that doesn't open. Throws when
    /// iOS refuses the read, as it does after a restart until the first unlock.
    func read() throws -> WidgetDigest? {
        guard let key = try keys.load() else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        return try? Self.open(data, key: key)
    }

    /// Without its key the file can't be opened, so a file this misses gives nothing away.
    func erase() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try keys.delete()
    }

    // File: header, then the AES-GCM combined box (nonce, ciphertext, tag) of a binary plist, as
    // `SnapshotFile` has it. Bump the version when a Stored type changes shape (convention, not
    // enforced).
    private static let formatVersion: UInt16 = 1
    private static let header = Data("MCWIDG".utf8) + withUnsafeBytes(of: formatVersion.bigEndian) { Data($0) }

    private static func seal(_ digest: WidgetDigest, key: SymmetricKey) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let box = try AES.GCM.seal(encoder.encode(StoredDigest(digest)), using: key, authenticating: header)
        guard let combined = box.combined else { throw WidgetDigestFormatError() }
        return header + combined
    }

    private static func open(_ data: Data, key: SymmetricKey) throws -> WidgetDigest {
        guard data.starts(with: header) else { throw WidgetDigestFormatError() }
        let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(header.count)))
        let plaintext = try AES.GCM.open(box, using: key, authenticating: header)
        return try PropertyListDecoder().decode(StoredDigest.self, from: plaintext).digest()
    }
}

private struct WidgetDigestFormatError: Error {}

private struct StoredDigest: Codable {
    struct Birthday: Codable {
        let name: String
        let date: String
        let opens: UInt
    }

    struct Reminder: Codable {
        let day: String
        let message: String
        let contactName: String
        let contact: UInt
    }

    let birthdays: [Birthday]
    let reminders: [Reminder]

    init(_ digest: WidgetDigest) {
        birthdays = digest.birthdays.map {
            Birthday(name: $0.name, date: $0.date.meerkatString, opens: $0.opens.rawValue)
        }
        reminders = digest.reminders.map {
            Reminder(day: PartialDate($0.day, yearKnown: true).meerkatString, message: $0.message,
                     contactName: $0.contactName, contact: $0.contact.rawValue)
        }
    }

    func digest() throws -> WidgetDigest {
        WidgetDigest(
            birthdays: try birthdays.map {
                WidgetDigest.Birthday(name: $0.name, date: try date($0.date), opens: ContactID(rawValue: $0.opens))
            },
            reminders: try reminders.map {
                let date = try date($0.day)
                guard let year = date.year else { throw WidgetDigestFormatError() }
                return WidgetDigest.Reminder(day: CalendarDay(year, date.month, date.day), message: $0.message,
                                             contactName: $0.contactName, contact: ContactID(rawValue: $0.contact))
            })
    }

    private func date(_ stored: String) throws -> PartialDate {
        guard let date = PartialDate(meerkat: stored) else { throw WidgetDigestFormatError() }
        return date
    }
}
