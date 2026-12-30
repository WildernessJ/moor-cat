import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case signedOut(server: ServerURL?, notice: String?)
        case signedIn(server: ServerURL)
    }

    private(set) var phase: Phase
    /// Nil until the saved copy or the server has supplied contacts in this session.
    private(set) var snapshot: Snapshot? {
        didSet {
            if let account, let snapshot {
                widgets?.publish(snapshot, for: account.client.credentials)
            } else {
                widgets?.clear()
            }
        }
    }
    private(set) var refreshError: MeerkatError?
    var isRefreshing: Bool { inFlight != nil }
    var directory: Directory { snapshot?.directory ?? .empty }
    /// Nil when signed out. One for the whole session: it keeps the order of the changes.
    private(set) var fieldSettingsEditor: FieldSettingsEditor?
    /// The snapshot's field settings with the changes still on their way.
    var fieldSettings: FieldSettings {
        let held = snapshot?.fieldSettings ?? .default
        return fieldSettingsEditor?.shown(held) ?? held
    }

    private let store: any CredentialStore
    private let file: SnapshotFile
    /// Nil in unit tests that don't look at the widgets, and in a build with no App Group.
    private let widgets: WidgetPublisher?
    private let stubProtocols: [AnyClass]
    private var account: Account?
    private var inFlight: Task<Void, Never>?
    /// Set by a 429. Meerkat sends no Retry-After; its bucket refills 100 requests a minute.
    private var rateLimitedAt: Date?
    static let rateLimitPause: TimeInterval = 60
    private(set) var revocation: Task<Void, Never>?
    /// The running thumbnail fill (#118); tests await it.
    private(set) var thumbnailFill: Task<Void, Never>?
    private let thumbnailPacing: ThumbnailPacing
    private static let thumbnailBatch = 20
    private let devicePollDelay: @Sendable (Duration) async throws -> Void
    private static let slowDownPause: Duration = .seconds(5)
    /// Writes landed while a refresh was in flight. That refresh may have read the server before
    /// them, so its result gets them again.
    private var landedPatches: [(Snapshot) -> Snapshot?] = []
    private static let log = Logger(subsystem: "org.holdy.moorcat", category: "snapshot")

    /// Does no file I/O: the unit-test host builds one too.
    init(store: any CredentialStore = KeychainCredentialStore(), snapshotFolder: URL, widgets: WidgetPublisher? = nil,
         stubProtocols: [AnyClass] = [], thumbnailPacing: ThumbnailPacing = .meerkat,
         devicePollDelay: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.store = store
        file = SnapshotFile(folder: snapshotFolder)
        self.widgets = widgets
        self.stubProtocols = stubProtocols
        self.thumbnailPacing = thumbnailPacing
        self.devicePollDelay = devicePollDelay
        if let credentials = try? store.load() {
            let client = MeerkatClient(credentials: credentials, stubProtocols: stubProtocols)
            account = Account(credentials, client: client, snapshotFolder: snapshotFolder)
            phase = .signedIn(server: credentials.server)
            fieldSettingsEditor = makeFieldSettingsEditor(client)
        } else {
            phase = .signedOut(server: nil, notice: nil)
        }
    }

    static let serverAddressRule = "Use an https:// address, or http:// for a server on your local network or Tailscale."

    func signIn(serverInput: String, identifier: String, password: String) async -> String? {
        guard let server = ServerURL(userInput: serverInput) else { return Self.serverAddressRule }
        guard let login = PasswordLogin(identifier: identifier, password: password) else {
            return "Enter your username or email and your password."
        }
        let credentials: Credentials
        do throws(SignInError) {
            credentials = try await MeerkatClient.mintCredentials(
                server: server, login: login, tokenName: MintedToken.name(signedInAt: .now),
                stubProtocols: stubProtocols)
        } catch {
            return Self.message(for: error)
        }
        let client = MeerkatClient(credentials: credentials, stubProtocols: stubProtocols)
        // Meerkat 1.2.0 to 1.4.x can make a token but are too old for the app: delete it again.
        // Any other failure here is left to the first refresh, as before.
        do throws(MeerkatError) {
            try await client.verify()
        } catch .serverTooOld {
            try? await client.revokeOwnToken()
            return Self.message(for: .serverTooOld)
        } catch {}
        return await adopt(credentials, client: client)
    }

    func signIn(serverInput: String, tokenInput: String) async -> String? {
        guard let server = ServerURL(userInput: serverInput) else { return Self.serverAddressRule }
        guard let token = APIToken(userInput: tokenInput) else {
            return "Paste an API token. It starts with meerkat_."
        }
        let credentials = Credentials(server: server, token: token)
        let candidate = MeerkatClient(credentials: credentials, stubProtocols: stubProtocols)
        do throws(MeerkatError) {
            try await candidate.verify()
        } catch {
            return Self.message(for: error)
        }
        return await adopt(credentials, client: candidate)
    }

    enum DeviceSignInStart {
        case started(DeviceAuthorization)
        case failed(message: String)
    }

    /// Starts a sign-in that the user approves in a browser; `finishDeviceSignIn` waits for the approval.
    func startDeviceSignIn(serverInput: String) async -> DeviceSignInStart {
        guard let server = ServerURL(userInput: serverInput) else { return .failed(message: Self.serverAddressRule) }
        do throws(DeviceSignInError) {
            return .started(try await MeerkatClient.startDeviceSignIn(
                server: server, tokenName: MintedToken.name(signedInAt: .now), stubProtocols: stubProtocols))
        } catch {
            return .failed(message: Self.message(for: error))
        }
    }

    /// Polls until the user decides in the browser. Nil when it signed in. Also nil when the calling
    /// task was cancelled, and then it changes no state. A lost connection doesn't end the wait: the
    /// phone can be offline while the user approves on another device.
    func finishDeviceSignIn(_ authorization: DeviceAuthorization) async -> String? {
        var delay = authorization.interval
        while !Task.isCancelled {
            do {
                try await devicePollDelay(delay)
            } catch {
                return nil
            }
            guard Date.now < authorization.expiresAt else { return Self.message(for: .expired) }
            let outcome = await poll(authorization)
            if Task.isCancelled {
                if case .success(.approved(let credentials)) = outcome {
                    let client = MeerkatClient(credentials: credentials, stubProtocols: stubProtocols)
                    revocation = Task { try? await client.revokeOwnToken() }
                }
                return nil
            }
            switch outcome {
            case .success(.approved(let credentials)):
                return await adopt(credentials, client: MeerkatClient(credentials: credentials, stubProtocols: stubProtocols))
            case .success(.pending), .failure(.meerkat(.unreachable)):
                delay = authorization.interval
            case .success(.slowDown):
                delay = authorization.interval + Self.slowDownPause
            case .failure(let error):
                return Self.message(for: error)
            }
        }
        return nil
    }

    /// Runs in its own task, so cancelling the wait never cancels a poll whose reply can hold the token.
    private func poll(_ authorization: DeviceAuthorization) async -> Result<DeviceSignInPoll, DeviceSignInError> {
        let stubProtocols = stubProtocols
        return await Task {
            do throws(DeviceSignInError) {
                return .success(try await MeerkatClient.pollDeviceSignIn(authorization, stubProtocols: stubProtocols))
            } catch {
                return .failure(error)
            }
        }.value
    }

    private func adopt(_ credentials: Credentials, client: MeerkatClient) async -> String? {
        do {
            try store.save(credentials)
        } catch {
            try? await client.revokeOwnToken()
            return "Moor Cat couldn't save the token in the Keychain."
        }
        resetSession()
        account = Account(credentials, client: client, snapshotFolder: file.folder)
        fieldSettingsEditor = makeFieldSettingsEditor(client)
        phase = .signedIn(server: credentials.server)
        return nil
    }

    /// Nil when the password changed. The API token stays good, so the session goes on.
    func changePassword(_ change: PasswordChange) async -> String? {
        guard let account else { return "Sign in again to change your password." }
        do throws(PasswordChangeError) {
            try await account.client.changePassword(change)
            return nil
        } catch {
            return Self.message(for: error)
        }
    }

    func signOut() {
        let client = account?.client
        forgetCredentials(notice: nil)
        guard let client, case .minted(let minted) = client.credentials.origin else { return }
        revocation = Task {
            do throws(MeerkatError) {
                try await client.revokeOwnToken()
            } catch {
                guard case .signedOut(let server, .none) = phase else { return }
                phase = .signedOut(server: server, notice: Self.unrevokedNotice(minted))
            }
        }
    }

    /// For the refreshes the app starts by itself (launch, return to the app). Within a minute of a
    /// 429 it sends nothing, so returning to the app again and again can't keep the server's bucket
    /// empty. A pull or Try Again still calls `refresh()`.
    func refreshIfDue(now: Date = .now) async {
        if let rateLimitedAt, now.timeIntervalSince(rateLimitedAt) < Self.rateLimitPause { return }
        await refresh()
    }

    func refresh() async {
        if let inFlight { return await inFlight.value }
        guard let account else { return }
        let task = Task { await sync(account) }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    /// Signed in, with a snapshot to place a saved record in.
    var canEdit: Bool { account != nil && snapshot != nil }

    /// Nil when the app can't edit. The editor lands its write only while this account is still
    /// signed in, so a save that finishes after a sign-out changes nothing.
    func editor<R: EditableResource>(_ target: EditTarget<R>) -> RecordEditor<R>? {
        guard let account, let snapshot else { return nil }
        let knownKeys: Set<R.Key> = if case .new(let parent) = target { R.knownKeys(in: parent, of: snapshot) } else { [] }
        let credentials = account.client.credentials
        return RecordEditor(target: target, client: account.client, photos: account.photos,
                            knownKeys: knownKeys) { [weak self] change in
            await self?.land(change, R.self, for: credentials)
        }
    }

    /// The one gate for every Complete and Skip action: signed in and the value in the snapshot.
    /// Skip only where completing keeps the record: skipping a record that completing deletes is a
    /// delete by another name.
    func canComplete<R: CompletableResource>(_: R.Type, _ key: R.Key, _ action: CompletionAction = .complete) -> Bool {
        guard account != nil, let snapshot, let seen = R.seen(key, in: snapshot) else { return false }
        return action == .complete || !R.vanishesOnCompletion(seen)
    }

    /// Nil exactly when `canComplete` is false. Lands like an editor, so a completion that finishes
    /// after a sign-out changes nothing.
    func completer<R: CompletableResource>(_: R.Type, _ key: R.Key, _ action: CompletionAction = .complete)
        -> RecordCompleter<R>? {
        guard canComplete(R.self, key, action), let account, let snapshot, let seen = R.seen(key, in: snapshot) else {
            return nil
        }
        let credentials = account.client.credentials
        return RecordCompleter(seen: seen, action: action, client: account.client) { [weak self] change in
            await self?.land(change, R.self, for: credentials)
        }
    }

    /// For a list's Complete and Skip actions: one at a time per list, which keeps the completer
    /// for its alert. The completion runs in its own task, so it lands even if the list goes away.
    func startCompleting<R: CompletableResource>(_ key: R.Key, _ action: CompletionAction = .complete,
                                                 after current: RecordCompleter<R>?) -> RecordCompleter<R>? {
        guard current?.isBusy != true, let completer = completer(R.self, key, action) else { return current }
        Task { await completer.complete() }
        return completer
    }

    /// Nil when the app can't edit or the snapshot doesn't hold the contact. Lands like an editor,
    /// so a write that finishes after a sign-out changes nothing.
    func birthdayReminderWriter(for id: ContactID) -> BirthdayReminderWriter? {
        guard let account, snapshot?.directory.person(id) != nil else { return nil }
        let credentials = account.client.credentials
        return BirthdayReminderWriter(contact: id, client: account.client) { [weak self] change in
            await self?.land(change, ReminderResource.self, for: credentials)
        }
    }

    /// Nil when the app can't edit or the snapshot doesn't hold the contact. Lands like an editor,
    /// so a change that finishes after a sign-out changes nothing.
    func photoUploader(for id: ContactID) -> PhotoUploader? {
        guard let account, snapshot?.directory.person(id) != nil else { return nil }
        let credentials = account.client.credentials
        return PhotoUploader(contact: id, client: account.client) { [weak self] landing in
            await self?.landPhoto(landing, of: id, for: credentials)
        }
    }

    /// Nil when the app can't edit or the snapshot doesn't hold the contact. Lands like an editor,
    /// so a write that finishes after a sign-out changes nothing.
    func contactArchiver(for id: ContactID) -> ContactArchiver? {
        guard let account, snapshot?.directory.person(id) != nil else { return nil }
        let credentials = account.client.credentials
        return ContactArchiver(contact: id, client: account.client) { [weak self] patch in
            await self?.land(for: credentials, patch)
        }
    }

    /// Nil when the app can't edit or the snapshot doesn't hold the contact. Lands like an editor,
    /// so a delete that finishes after a sign-out changes nothing.
    func reminderDeleter(for id: ContactID) -> ReminderDeleter? {
        guard let account, snapshot?.directory.person(id) != nil else { return nil }
        let credentials = account.client.credentials
        return ReminderDeleter(contact: id, client: account.client) { [weak self] patch in
            await self?.land(for: credentials, patch)
        }
    }

    /// Lands like a contact editor, so a change that finishes after a sign-out changes nothing.
    private func makeFieldSettingsEditor(_ client: MeerkatClient) -> FieldSettingsEditor {
        FieldSettingsEditor(client: client) { [weak self] value in
            await self?.land(for: client.credentials) { $0.replacing(fieldSettings: $0.fieldSettings.replacing(value)) }
        }
    }

    /// Nil when signed out or the snapshot doesn't hold the contact. Nothing lands: the snapshot
    /// holds no history (ADR-0020).
    func reminderHistory(for id: ContactID) -> ReminderHistory? {
        guard let account, snapshot?.directory.person(id) != nil else { return nil }
        return ReminderHistory(contact: id, client: account.client)
    }

    /// Only Meerkat 2.0 has a trash (ADR-0023).
    var hasTrash: Bool { canEdit && fieldSettings.release == .v2 }

    /// Only Meerkat 2.0 can remove a contact's photo (ADR-0023).
    func canRemovePhoto(of person: Person) -> Bool {
        canEdit && fieldSettings.release == .v2 && person.photo != nil
    }

    func contactTrash() -> ContactTrash? {
        guard hasTrash, let account else { return nil }
        let credentials = account.client.credentials
        return ContactTrash(client: account.client) { [weak self] in
            Task { await self?.refreshAfterServerChange(for: credentials) }
        }
    }

    /// Only Meerkat 2.0 can change many contacts at once (ADR-0023).
    var canBulkEdit: Bool { canEdit && fieldSettings.release == .v2 }

    func bulkEditor() -> BulkEditor? {
        guard canBulkEdit, let account else { return nil }
        let credentials = account.client.credentials
        return BulkEditor(client: account.client) { [weak self] in
            await self?.refreshAfterServerChange(for: credentials)
        }
    }

    /// For a change whose reply doesn't say what the contacts now hold: a restore from the trash or a
    /// bulk edit. A refresh in flight may have read the server before the change, so this waits for it
    /// and starts another. Does nothing after a sign-out.
    private func refreshAfterServerChange(for credentials: Credentials) async {
        if let running = inFlight {
            await running.value
            // This can resume before the caller that started it, and `refresh()` would join the ended task.
            if inFlight == running { inFlight = nil }
        }
        guard account?.client.credentials == credentials else { return }
        await refresh()
    }

    /// The local thumbnail stands until the next refresh brings Meerkat's own. The uploaded photo
    /// goes into the photo store under its new name first, so the page shows it without a download.
    private func landPhoto(_ landing: PhotoLanding, of id: ContactID, for credentials: Credentials) async {
        guard let account, account.client.credentials == credentials else { return }
        if case .replaced(let ref, let upload) = landing { account.photos.save(upload.photo, as: .contact(id, ref)) }
        await land(for: credentials) { snapshot in
            let directory = switch landing {
            case .replaced(let ref, let upload):
                snapshot.directory.updatingPhoto(of: id, to: ref, thumbnail: upload.thumbnailJPEG)
            case .removed:
                snapshot.directory.removingPhoto(of: id)
            }
            return directory.map { snapshot.replacing(directory: $0) }
        }
    }

    private func land<R: EditableResource>(_ change: RecordChange<R.Value>, _: R.Type, for credentials: Credentials) async {
        await land(for: credentials) { R.patch($0, change) }
    }

    /// ADR-0011 step 4, from the server's reply: no refresh, which would spend a dozen requests of
    /// the shared rate limit on every save. `patch` is nil when only a refresh can tell.
    private func land(for credentials: Credentials, _ patch: @escaping (Snapshot) -> Snapshot?) async {
        guard let account, account.client.credentials == credentials, let snapshot else { return }
        if isRefreshing { landedPatches.append(patch) }
        guard let patched = patch(snapshot) else {
            Task { await refresh() }
            return
        }
        self.snapshot = patched
        // A replaced or removed picture, and those of a deleted record, leave the phone now, not at
        // the next refresh.
        account.photos.forget(snapshot.photoKeys.subtracting(patched.photoKeys))
        await persist(patched, for: account)
    }

    /// The current account's full photo; nil when signed out, or when neither the phone nor the
    /// server gives it.
    func photo(for key: PhotoKey) async -> PhotoJPEG? {
        await account?.photos.photo(for: key)
    }

    /// Reads the saved copy before the network, in the same task, so the copy can never replace
    /// fresher contacts and a sign-out's cancel stops both steps.
    private func sync(_ account: Account) async {
        if snapshot == nil, let saved = await file.load(key: account.key) {
            guard !Task.isCancelled else { return }
            snapshot = saved
        }
        landedPatches = []
        do throws(MeerkatError) {
            var fresh = try await account.client.snapshot()
            guard !Task.isCancelled else { return }
            if let snapshot {
                fresh = fresh.replacing(directory: fresh.directory.carryingThumbnails(from: snapshot.directory))
            }
            // A patch the server data already holds is a no-op: patches upsert and delete by id.
            let current = landedPatches.reduce(fresh) { $1($0) ?? $0 }
            landedPatches = []
            snapshot = current
            refreshError = nil
            rateLimitedAt = nil
            await persist(current, for: account)
            await account.photos.retain(current.photoKeys)
            fillThumbnails(for: account)
        } catch .tokenRejected {
            guard !Task.isCancelled else { return }
            forgetCredentials(notice: Self.message(for: .tokenRejected))
        } catch {
            guard !Task.isCancelled else { return }
            refreshError = error
            if error == .rateLimited { rateLimitedAt = .now }
        }
    }

    /// Fetches the pending thumbnails in list order, so the top of the Contacts list fills first, and
    /// lands them in batches. A missing or unreadable one stays pending for the next refresh. A 429
    /// or a lost connection stops the fill; a sign-out or the next refresh cancels it, and what it
    /// already fetched still lands unless the account signed out.
    private func fillThumbnails(for account: Account) {
        thumbnailFill?.cancel()
        let pending = directory.pendingThumbnails
        guard !pending.isEmpty else {
            thumbnailFill = nil
            return
        }
        let credentials = account.client.credentials
        let pacing = thumbnailPacing
        thumbnailFill = Task {
            var fetched: [ThumbnailRef: Data] = [:]
            fetching: for (index, ref) in pending.enumerated() {
                try? await Task.sleep(for: pacing.delay(before: index))
                if Task.isCancelled { break fetching }
                do throws(MeerkatError) {
                    fetched[ref] = try await account.client.thumbnail(ref).data
                } catch .notFound, .unexpectedResponse, .server {
                    continue
                } catch {
                    if error == .rateLimited { rateLimitedAt = .now }
                    break fetching
                }
                if fetched.count == Self.thumbnailBatch {
                    await landThumbnails(fetched, for: credentials)
                    fetched = [:]
                }
            }
            // Lands even when cancelled: `land` drops it after a sign-out and keeps it through a refresh.
            await landThumbnails(fetched, for: credentials)
        }
    }

    private func landThumbnails(_ fetched: [ThumbnailRef: Data], for credentials: Credentials) async {
        guard !fetched.isEmpty else { return }
        await land(for: credentials) { $0.replacing(directory: $0.directory.filling(fetched)) }
    }

    private func persist(_ snapshot: Snapshot, for account: Account) async {
        do {
            try await file.save(snapshot, key: account.key)
        } catch {
            let error = error as NSError
            Self.log.error("Snapshot not saved: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
        }
    }

    private func forgetCredentials(notice: String?) {
        var notice = notice
        do {
            try store.delete()
        } catch {
            notice = "Moor Cat couldn't remove the token from the Keychain."
        }
        let server: ServerURL? = switch phase {
        case .signedIn(let server): server
        case .signedOut(let server, _): server
        }
        resetSession()
        phase = .signedOut(server: server, notice: notice)
    }

    private func resetSession() {
        account?.photos.close()
        inFlight?.cancel()
        inFlight = nil
        thumbnailFill?.cancel()
        thumbnailFill = nil
        account = nil
        fieldSettingsEditor = nil
        snapshot = nil
        refreshError = nil
        rateLimitedAt = nil
        landedPatches = []
        // Tidiness only: a file this misses, or a save that lands after it, is sealed with a key
        // the next account can't derive.
        file.remove()
        PhotoStore.erase(in: file.folder)
    }

    static func message(for error: MeerkatError) -> String {
        switch error {
        case .tokenRejected:
            "The server rejected the API token. Sign in again."
        case .notFound:
            "The server couldn't find that."
        case .rateLimited:
            "The server is limiting requests. Wait a minute, then pull down to refresh."
        case .notMeerkat(let status):
            "That address answered, but not as a Meerkat server (HTTP \(status)). Check the address."
        case .server(_, let message):
            "The server reported an error: \(message)"
        case .unreachable(.serverCertificateUntrusted), .unreachable(.serverCertificateHasBadDate),
             .unreachable(.serverCertificateHasUnknownRoot), .unreachable(.serverCertificateNotYetValid),
             .unreachable(.secureConnectionFailed):
            "The server's certificate isn't trusted, so Moor Cat won't send it your sign-in."
        case .unreachable(.notConnectedToInternet), .unreachable(.dataNotAllowed),
             .unreachable(.internationalRoamingOff):
            "This iPhone is offline."
        // Away from home, a name that resolves only at home fails the lookup, and a home address
        // that answers only there or through a VPN times out or refuses (#26).
        case .unreachable(.cannotFindHost), .unreachable(.dnsLookupFailed):
            "Can't find the server. If it's only reachable at home or through a VPN, connect to that first. Otherwise check the address."
        case .unreachable(.timedOut), .unreachable(.cannotConnectToHost):
            "The server didn't answer. If it's only reachable at home or through a VPN, connect to that first."
        case .unreachable:
            "Can't reach the server. Check the address and your connection."
        case .unexpectedResponse(let context):
            "The server's reply couldn't be read (\(context)). Moor Cat supports Meerkat 1.8.0 and later."
        case .serverTooOld:
            "Moor Cat needs Meerkat 1.8.0 or later. This server is older."
        }
    }

    static func message(for error: SignInError) -> String {
        switch error {
        case .wrongPassword:
            "The username or password is wrong."
        case .lockedOut(let until):
            "Too many failed sign-ins. Try again at \(until.formatted(date: .omitted, time: .shortened))."
        case .noSessionCookie:
            "The server accepted the password but sent no session. Paste an API token instead."
        case .mintFailed(let error):
            "Signed in, but Moor Cat couldn't create an API token. \(message(for: error))"
        case .meerkat(let error):
            message(for: error)
        }
    }

    static func message(for error: DeviceSignInError) -> String {
        switch error {
        case .unsupported:
            "Browser sign-in needs Meerkat 2.0 or later. Check the address, or sign in with a password or an API token."
        case .denied:
            "The sign-in was denied in the browser. To try again, tap Cancel and start again."
        case .expired:
            "The sign-in request expired. To try again, tap Cancel and start again."
        case .meerkat(let error):
            message(for: error)
        }
    }

    /// Nil while the form still lacks a password: nothing is wrong yet.
    static func message(for problem: PasswordChange.Problem) -> String? {
        switch problem {
        case .incomplete: nil
        case .confirmationDiffers: "The new passwords don't match."
        case .sameAsCurrent: "The new password must differ from the current one."
        }
    }

    static func message(for error: PasswordChangeError) -> String {
        switch error {
        case .wrongCurrent:
            "The current password is wrong."
        case .failed(.gone):
            message(for: .notFound)
        case .failed(.rejected(let reason)):
            reason
        case .failed(.notSaved(let error)):
            message(for: error)
        case .failed(.outcomeUnknown(let error)):
            "Moor Cat can't tell whether the server changed the password. Tap Save to check. "
                + message(for: error)
        }
    }

    static func unrevokedNotice(_ token: MintedToken) -> String {
        "Signed out, but Moor Cat couldn't delete its API token “\(token.name)” on the server. Delete it in Meerkat's settings."
    }
}

/// Meerkat's limiter (`backend/middleware/rate_limiter.go`, 1.8.0 and later) gives each address a
/// bucket of 500 requests that refills one every 600 ms. The fill sends `burst` at once, well inside
/// the bucket, then one per `interval`, slower than the refill, so the bucket never drains and a
/// refresh or an edit still gets through.
struct ThumbnailPacing: Sendable {
    let burst: Int
    let interval: Duration

    static let meerkat = ThumbnailPacing(burst: 50, interval: .seconds(1))

    func delay(before index: Int) -> Duration { index < burst ? .zero : interval }
}

/// Everything one account owns, built in one place, so a refresh or a photo request reads and
/// writes only its own account's files.
private struct Account: Sendable {
    let client: MeerkatClient
    let key: SnapshotKey
    let photos: PhotoStore

    init(_ credentials: Credentials, client: MeerkatClient, snapshotFolder: URL) {
        self.client = client
        key = SnapshotKey(credentials)
        photos = PhotoStore(snapshotFolder: snapshotFolder, credentials: credentials, client: client)
    }
}
