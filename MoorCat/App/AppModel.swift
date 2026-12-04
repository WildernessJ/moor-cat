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
    private(set) var snapshot: Snapshot?
    private(set) var refreshError: MeerkatError?
    var isRefreshing: Bool { inFlight != nil }
    var directory: Directory { snapshot?.directory ?? .empty }

    private let store: any CredentialStore
    private let file: SnapshotFile
    private let stubProtocols: [AnyClass]
    /// Client and key together, so a refresh task reads and writes only its own account's file.
    private var account: (client: MeerkatClient, key: SnapshotKey)?
    private var inFlight: Task<Void, Never>?
    private static let log = Logger(subsystem: "org.holdy.moorcat", category: "snapshot")

    /// Does no file I/O: the unit-test host builds one too.
    init(store: any CredentialStore = KeychainCredentialStore(), snapshotFolder: URL,
         stubProtocols: [AnyClass] = []) {
        self.store = store
        file = SnapshotFile(folder: snapshotFolder)
        self.stubProtocols = stubProtocols
        if let credentials = try? store.load() {
            account = (MeerkatClient(credentials: credentials, stubProtocols: stubProtocols), SnapshotKey(credentials))
            phase = .signedIn(server: credentials.server)
        } else {
            phase = .signedOut(server: nil, notice: nil)
        }
    }

    func signIn(serverInput: String, tokenInput: String) async -> String? {
        guard let server = ServerURL(userInput: serverInput) else {
            return "Enter the server's https:// address."
        }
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
        do {
            try store.save(credentials)
        } catch {
            return "Moor Cat couldn't save the token in the Keychain."
        }
        resetSession()
        account = (candidate, SnapshotKey(credentials))
        phase = .signedIn(server: server)
        return nil
    }

    func signOut() {
        forgetCredentials(notice: nil)
    }

    func refresh() async {
        if let inFlight { return await inFlight.value }
        guard let account else { return }
        let task = Task { await sync(account.client, key: account.key) }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    /// Reads the saved copy before the network, in the same task, so the copy can never replace
    /// fresher contacts and a sign-out's cancel stops both steps.
    private func sync(_ client: MeerkatClient, key: SnapshotKey) async {
        if snapshot == nil, let saved = await file.load(key: key) {
            guard !Task.isCancelled else { return }
            snapshot = saved
        }
        do throws(MeerkatError) {
            let fieldSettings = try await client.fieldSettings()
            let directory = try await client.directory()
            guard !Task.isCancelled else { return }
            let fresh = Snapshot(directory: directory, fieldSettings: fieldSettings, fetchedAt: .now)
            snapshot = fresh
            refreshError = nil
            do {
                try await file.save(fresh, key: key)
            } catch {
                let error = error as NSError
                Self.log.error("Snapshot not saved: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
            }
        } catch .tokenRejected {
            guard !Task.isCancelled else { return }
            forgetCredentials(notice: Self.message(for: .tokenRejected))
        } catch {
            guard !Task.isCancelled else { return }
            refreshError = error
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
        inFlight?.cancel()
        inFlight = nil
        account = nil
        snapshot = nil
        refreshError = nil
        // Tidiness only: a file this misses, or a save that lands after it, is sealed with a key
        // the next account can't derive.
        file.remove()
    }

    static func message(for error: MeerkatError) -> String {
        switch error {
        case .tokenRejected:
            "The server rejected the API token. Paste a new one."
        case .notFound:
            "The server couldn't find that."
        case .rateLimited:
            "The server is limiting requests. Try again in a minute."
        case .notMeerkat(let status):
            "That address answered, but not as a Meerkat server (HTTP \(status)). Check the address."
        case .server(_, let message):
            "The server reported an error: \(message)"
        case .unreachable(.serverCertificateUntrusted), .unreachable(.serverCertificateHasBadDate),
             .unreachable(.serverCertificateHasUnknownRoot), .unreachable(.serverCertificateNotYetValid),
             .unreachable(.secureConnectionFailed):
            "The server's certificate isn't trusted, so Moor Cat won't send it your token."
        case .unreachable:
            "Can't reach the server. Check the address and your connection."
        case .unexpectedResponse(let context):
            "The server's reply couldn't be read (\(context)). Moor Cat supports Meerkat 1.8."
        }
    }
}
