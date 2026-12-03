import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case signedOut(server: ServerURL?, notice: String?)
        case signedIn(server: ServerURL)
    }

    private(set) var phase: Phase
    private(set) var directory: Directory = .empty
    private(set) var lastRefresh: Date?
    private(set) var refreshError: MeerkatError?
    var isRefreshing: Bool { inFlight != nil }

    private let store: any CredentialStore
    private let stubProtocols: [AnyClass]
    private var client: MeerkatClient?
    private var inFlight: Task<Void, Never>?

    init(store: any CredentialStore = KeychainCredentialStore(), stubProtocols: [AnyClass] = []) {
        self.store = store
        self.stubProtocols = stubProtocols
        if let credentials = try? store.load() {
            client = MeerkatClient(credentials: credentials, stubProtocols: stubProtocols)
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
        client = candidate
        phase = .signedIn(server: server)
        return nil
    }

    func signOut() {
        forgetCredentials(notice: nil)
    }

    /// Coalesces: a call while a refresh runs waits for that one instead of sending a second
    /// set of requests into Meerkat's per-IP rate limit.
    func refresh() async {
        if let inFlight { return await inFlight.value }
        guard let client else { return }
        let task = Task { await load(from: client) }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    private func load(from client: MeerkatClient) async {
        do throws(MeerkatError) {
            let snapshot = try await client.directory()
            guard !Task.isCancelled else { return }
            directory = snapshot
            lastRefresh = .now
            refreshError = nil
        } catch .tokenRejected {
            guard !Task.isCancelled else { return }
            // Only Meerkat's own 401 codes map here, so the stored token is known to be bad.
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
        client = nil
        directory = .empty
        lastRefresh = nil
        refreshError = nil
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
