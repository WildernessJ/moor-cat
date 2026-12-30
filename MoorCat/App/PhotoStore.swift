import CryptoKit
import Foundation
import Synchronization

/// One account's full photos of contacts, notes and activities, fetched when a view asks and kept
/// for offline use, sealed like the snapshot (ADR-0003). `AppModel` builds one per account and
/// closes it at sign-out.
///
/// A file's name is an HMAC of the photo's key, so it reveals neither the record nor the photo's
/// server name, and a new picture gets a new name. Which files should exist follows from the
/// snapshot alone (`retain(_:)`), so there is no index to keep in step with the folder.
final class PhotoStore: Sendable {
    private let folder: URL
    private let client: MeerkatClient
    private let sealKey: SymmetricKey
    private let nameKey: SymmetricKey
    private let state = Mutex(State())

    private struct State {
        var isClosed = false
        /// One download per file name, shared by every caller that asks meanwhile.
        var inFlight: [String: Task<PhotoJPEG?, Never>] = [:]
    }

    /// Does no file I/O: the unit-test host builds an `AppModel`, and through it one of these.
    init(snapshotFolder: URL, credentials: Credentials, client: MeerkatClient) {
        folder = Self.folder(in: snapshotFolder)
        self.client = client
        sealKey = credentials.derivedKey(info: "moorcat.photos.seal.v1")
        nameKey = credentials.derivedKey(info: "moorcat.photos.name.v1")
    }

    static func folder(in snapshotFolder: URL) -> URL {
        snapshotFolder.appending(path: "Photos", directoryHint: .isDirectory)
    }

    /// Removes every account's saved photos without needing a key.
    static func erase(in snapshotFolder: URL) {
        try? FileManager.default.removeItem(at: folder(in: snapshotFolder))
    }

    /// The saved photo, else the server's (then saved). Nil when the server has none or can't be
    /// reached, or the store is closed. A failure is not remembered, so the next call asks again.
    func photo(for key: PhotoKey) async -> PhotoJPEG? {
        guard !state.withLock({ $0.isClosed }) else { return nil }
        let name = fileName(key)
        if let saved = read(name) { return saved }
        let download: Task<PhotoJPEG?, Never>? = state.withLock { state in
            guard !state.isClosed else { return nil }
            if let running = state.inFlight[name] { return running }
            let task = Task { await self.download(key, as: name) }
            state.inFlight[name] = task
            return task
        }
        guard let download else { return nil }
        let photo = await download.value
        state.withLock { state in
            if state.inFlight[name] == download { state.inFlight[name] = nil }
        }
        return photo
    }

    /// Removes every file that `keys` doesn't name: a changed or removed picture, a deleted
    /// record, another account's leftover. Call only with the keys of a complete snapshot. A
    /// download for a ref this makes stale can still land; the next call removes it.
    func retain(_ keys: Set<PhotoKey>) async {
        let wanted = Set(keys.map(fileName))
        // Under the lock, so a closed store never deletes the next account's files.
        state.withLock { state in
            guard !state.isClosed else { return }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path())) ?? []
            for name in names where !wanted.contains(name) {
                try? FileManager.default.removeItem(at: folder.appending(path: name))
            }
        }
    }

    /// Removes these saved photos, as the next `retain` would once they leave the snapshot. Unlike
    /// `retain`, it touches no other file, so it is safe while other writes land.
    func forget(_ keys: Set<PhotoKey>) {
        guard !keys.isEmpty else { return }
        let names = keys.map(fileName)
        state.withLock { state in
            guard !state.isClosed else { return }
            for name in names { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        }
    }

    /// No file is written by this store after this returns. Synchronous so `AppModel` can call it
    /// from its synchronous sign-out. Idempotent.
    func close() {
        state.withLock { state in
            state.isClosed = true
            for task in state.inFlight.values { task.cancel() }
            state.inFlight = [:]
        }
    }

    /// Keeps `photo` as the picture `key`, as a download would: the page then shows an uploaded
    /// photo without fetching it back. Does nothing once the store is closed.
    func save(_ photo: PhotoJPEG, as key: PhotoKey) {
        _ = save(photo, as: fileName(key))
    }

    private func download(_ key: PhotoKey, as name: String) async -> PhotoJPEG? {
        guard let photo = try? await client.photo(key), !Task.isCancelled else { return nil }
        return save(photo, as: name) ? photo : nil
    }

    /// False when the store is closed.
    private func save(_ photo: PhotoJPEG, as name: String) -> Bool {
        let sealed = try? seal(photo, name: name)
        // The write holds the lock `close()` takes, so it can't land after sign-out.
        return state.withLock { state in
            guard !state.isClosed else { return false }
            if let sealed { try? write(sealed, as: name) }
            return true
        }
    }

    private func write(_ sealed: Data, as name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Flag the folder, not the file: the atomic write replaces the file and drops its flags.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try sealed.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtection])
    }

    private func read(_ name: String) -> PhotoJPEG? {
        let url = folder.appending(path: name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let photo = try? open(data, name: name) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return photo
    }

    /// A contact's text starts with its number, as in the files of earlier versions, and an item's
    /// with a word, so no two keys share a text.
    private func fileName(_ key: PhotoKey) -> String {
        let text = switch key {
        case .contact(let id, let ref): "\(id.rawValue):\(ref.serverName)"
        case .item(.note(let id), let ref): "note:\(id):\(ref.serverName)"
        case .item(.activity(let id), let ref): "activity:\(id):\(ref.serverName)"
        }
        let code = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: nameKey)
        return code.prefix(16).map { String(format: "%02x", $0) }.joined() + ".sealed"
    }

    // File: header, then the AES-GCM combined box of the JPEG. The header and the file name are the
    // authenticated data, so a file copied onto another picture's name fails like any damage.
    private static let header = Data("MCPHOTO".utf8) + withUnsafeBytes(of: UInt16(1).bigEndian) { Data($0) }

    private func seal(_ photo: PhotoJPEG, name: String) throws -> Data {
        guard let box = try AES.GCM.seal(photo.data, using: sealKey, authenticating: Self.header + Data(name.utf8))
            .combined
        else { throw PhotoFormatError() }
        return Self.header + box
    }

    private func open(_ data: Data, name: String) throws -> PhotoJPEG {
        guard data.starts(with: Self.header) else { throw PhotoFormatError() }
        let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(Self.header.count)))
        let plaintext = try AES.GCM.open(box, using: sealKey, authenticating: Self.header + Data(name.utf8))
        guard let photo = PhotoJPEG(plaintext) else { throw PhotoFormatError() }
        return photo
    }
}

private struct PhotoFormatError: Error {}
