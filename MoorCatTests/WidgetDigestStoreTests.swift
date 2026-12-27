import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import MoorCat

@Suite struct WidgetDigestStoreTests {
    private let store = WidgetDigestStore(folder: Sample.temporaryFolder(), keys: InMemoryWidgetKeyStore())
    private let key = SymmetricKey(size: .bits256)
    private let digest = WidgetDigest(
        birthdays: [.init(name: "Zoë Smith", date: PartialDate(meerkat: "--02-29")!, opens: ContactID(rawValue: 3)),
                    .init(name: "Emma", date: PartialDate(meerkat: "2019-12-25")!, opens: ContactID(rawValue: 1))],
        reminders: [.init(day: CalendarDay(2026, 12, 6), message: "Send a card\nand a cake", contactName: "Bob Smith",
                          contact: ContactID(rawValue: 2))])

    @Test func aWrittenDigestReadsBackTheSame() throws {
        #expect(try store.read() == nil)
        try store.write(digest, key: key)
        #expect(try store.read() == digest)
        let next = WidgetDigest(birthdays: [], reminders: [])
        try store.write(next, key: SymmetricKey(size: .bits256))
        #expect(try store.read() == next)
    }

    @Test func erasingRemovesTheKeyAndTheFile() throws {
        try store.write(digest, key: key)
        try store.erase()
        #expect(try store.read() == nil)
        #expect(try store.keys.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: store.url.path()))
        try store.erase()
    }

    @Test func theFileStaysOutOfBackupsAndHoldsNoPlainText() throws {
        try store.write(digest, key: key)
        #expect(try store.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let file = try Data(contentsOf: store.url)
        for text in ["Emma", "Send a card", "Bob Smith"] { #expect(file.range(of: Data(text.utf8)) == nil) }
    }

    @Test func aFileThatAnotherKeySealedOrThatIsDamagedReadsAsNoDigest() throws {
        try store.write(digest, key: key)
        let valid = try Data(contentsOf: store.url)

        try store.keys.save(SymmetricKey(size: .bits256))
        #expect(try store.read() == nil)

        try store.keys.save(key)
        #expect(try store.read() == digest)
        var flipped = valid
        flipped[valid.count / 2] ^= 1
        var otherVersion = valid
        otherVersion[7] = 0xFF
        for damaged in [Data(), valid.prefix(8), valid.dropLast(), flipped, otherVersion] {
            try damaged.write(to: store.url)
            #expect(try store.read() == nil)
        }
    }

    /// After a restart iOS refuses both reads until the first unlock. That is not "no digest": the
    /// widget must ask again soon.
    @Test func aRefusedReadThrows() throws {
        let refused = WidgetDigestStore(folder: store.folder, keys: InMemoryWidgetKeyStore(refuses: true))
        #expect(throws: KeychainError.self) { try refused.read() }

        try store.keys.save(key)
        try FileManager.default.createDirectory(at: store.url, withIntermediateDirectories: true)
        #expect(throws: CocoaError.self) { try store.read() }
    }
}

/// These use the app's real Keychain, with item names no app uses.
@Suite struct WidgetKeychainTests {
    private let group: String

    init() throws { group = try #require(Bundle.main.object(forInfoDictionaryKey: "MoorCatAppGroup") as? String) }

    @Test func savesLoadsAndDeletesTheKeyInTheAppGroup() throws {
        let keys = KeychainWidgetKeyStore(accessGroup: group, service: "org.holdy.moorcat.tests.\(UUID().uuidString)")
        let key = SymmetricKey(size: .bits256)
        #expect(try keys.load() == nil)
        try keys.save(key)
        #expect(try keys.load() == key)
        try keys.delete()
        #expect(try keys.load() == nil)
        try keys.delete()
    }

    /// The extension can read everything in the App Group, so the token must never land there.
    @Test func theCredentialsStayOutOfTheAppGroup() throws {
        let service = "org.holdy.moorcat.tests.\(UUID().uuidString)"
        let credentials = KeychainCredentialStore(service: service)
        try credentials.save(Sample.credentials)
        #expect(try credentials.load() == Sample.credentials)
        #expect(try KeychainItem(service: service, accessGroup: group).load() == nil)
        try credentials.delete()
    }

    @Test func aDebugBuildHasItsOwnAppGroup() {
        #expect(group == "group.org.holdy.moorcat.dev")
        #expect(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil)
    }
}

final class InMemoryWidgetKeyStore: WidgetKeyStore {
    private let key = Mutex<SymmetricKey?>(nil)
    private let refuses: Bool

    init(refuses: Bool = false) { self.refuses = refuses }

    private func check() throws { if refuses { throw KeychainError(status: errSecInteractionNotAllowed) } }

    func load() throws -> SymmetricKey? {
        try check()
        return key.withLock { $0 }
    }

    func save(_ new: SymmetricKey) throws {
        try check()
        key.withLock { $0 = new }
    }

    func delete() throws {
        try check()
        key.withLock { $0 = nil }
    }
}
