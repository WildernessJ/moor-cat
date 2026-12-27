import Foundation
import Synchronization
import Testing
@testable import MoorCat

/// Meerkat 1.8.0's `POST /users/change-password` over one account's password. As its handler does, it
/// checks the new password's length first, then the current password, then that the two differ.
private final class PasswordServer: Sendable {
    typealias Middleware = @Sendable (URLRequest, _ meerkat: (URLRequest) -> StubServer.Reply) throws
        -> StubServer.Reply

    let stub: StubServer
    private let account: Account

    private final class Account: Sendable {
        let password: Mutex<String>
        init(_ password: String) { self.password = Mutex(password) }

        func respond(_ request: URLRequest) -> StubServer.Reply {
            guard request.httpMethod == "POST", StubServer.path(request) == "/api/v1/users/change-password" else {
                return .init(status: 404, body: Fixture.error("NOT_FOUND", "Route not found"))
            }
            let body = StubServer.json(request)
            let current = body["current_password"] as? String, new = body["new_password"] as? String ?? ""
            guard new.count >= 8 else { return PasswordServer.invalid(["NewPassword": PasswordServer.weak("NewPassword")]) }
            return password.withLock { stored in
                if current != stored { return PasswordServer.refused("current_password", "Current password is incorrect") }
                if new == stored {
                    return PasswordServer.refused("new_password", "New password must differ from current password")
                }
                stored = new
                return .init(status: 200, body: Fixture.json(["message": "Password updated successfully"]))
            }
        }
    }

    init(password: String, middleware: Middleware? = nil) {
        let account = Account(password)
        self.account = account
        stub = StubServer { request in try middleware?(request, account.respond) ?? account.respond(request) }
    }

    var password: String { account.password.withLock { $0 } }

    static func refused(_ field: String, _ reason: String) -> StubServer.Reply {
        .init(status: 400, body: Fixture.error("INVALID_INPUT", "Invalid value for field '\(field)'",
                                               details: ["field": field, "reason": reason]))
    }

    static func invalid(_ details: [String: Any]?, _ message: String = "Request validation failed") -> StubServer.Reply {
        .init(status: 400, body: Fixture.error("VALIDATION_ERROR", message, details: details))
    }

    static func weak(_ field: String) -> String {
        "\(field) is too weak. Use a longer password (15+ characters) or a passphrase (20+ characters). "
            + "Avoid common passwords."
    }
}

@Suite struct PasswordChangeTests {
    private static let old = " old pass word ", new = " new pass word "

    private func change(from current: String = old, to new: String = new) throws -> PasswordChange {
        try PasswordChange(current: current, new: new, confirmation: new)
    }

    @Test func sendsBothPasswordsAsTypedWithTheToken() async throws {
        let server = PasswordServer(password: Self.old)
        try await server.stub.client().changePassword(change())

        #expect(server.password == Self.new)
        #expect(server.stub.requests.count == 1)
        let request = try #require(server.stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/users/change-password")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(StubServer.json(request) as? [String: String]
            == ["current_password": " old pass word ", "new_password": " new pass word "])
    }

    @Test func wrongCurrentPasswordChangesNothing() async throws {
        let server = PasswordServer(password: "something else")
        await #expect(throws: PasswordChangeError.wrongCurrent) {
            try await server.stub.client().changePassword(change())
        }
        #expect(server.password == "something else")
    }

    /// Meerkat changed the password and the reply was lost. Trying the same change again succeeds.
    @Test func resendAfterALostReplySucceeds() async throws {
        let calls = Counter()
        let server = PasswordServer(password: Self.old) { request, meerkat in
            let reply = meerkat(request)
            if calls.next() == 1 { throw URLError(.networkConnectionLost) }
            return reply
        }
        let client = server.stub.client()

        await #expect(throws: PasswordChangeError.failed(.outcomeUnknown(.unreachable(.networkConnectionLost)))) {
            try await client.changePassword(change())
        }
        #expect(server.password == Self.new)
        try await client.changePassword(change())
        #expect(server.password == Self.new)
    }

    @Test func unansweredCheckAfterARefusalLeavesTheOutcomeUnknown() async throws {
        let calls = Counter()
        let server = PasswordServer(password: "something else") { request, meerkat in
            if calls.next() == 2 { throw URLError(.notConnectedToInternet) }
            return meerkat(request)
        }
        await #expect(throws: PasswordChangeError.failed(.outcomeUnknown(.unreachable(.notConnectedToInternet)))) {
            try await server.stub.client().changePassword(change())
        }
    }

    @Test(arguments: [
        (PasswordServer.invalid(["NewPassword": PasswordServer.weak("NewPassword")]), PasswordServer.weak("The new password")),
        (PasswordServer.invalid(["new_password": PasswordServer.weak("new_password")]), PasswordServer.weak("The new password")),
        (PasswordServer.invalid(["NewPassword": "NewPassword must be at least 8 characters"]),
         "The new password must be at least 8 characters."),
        (PasswordServer.invalid(nil, "password must not exceed 72 characters"),
         "The new password must not exceed 72 characters."),
    ])
    func refusedNewPasswordReadsAsASentence(_ reply: StubServer.Reply, _ message: String) async throws {
        let server = StubServer { _ in reply }
        await #expect(throws: PasswordChangeError.failed(.rejected(message: message))) {
            try await server.client().changePassword(change())
        }
        #expect(server.requests.count == 1)
    }

    @Test(arguments: [
        (StubServer.Reply(status: 403, body: Fixture.error("FORBIDDEN", "Password changes are disabled in demo mode")),
         SendFailure.notSaved(.server(code: "FORBIDDEN", message: "Password changes are disabled in demo mode"))),
        (StubServer.Reply(status: 401, body: Fixture.error("TOKEN_INVALID")), .notSaved(.tokenRejected)),
        (StubServer.Reply(status: 502, body: Data("<html>".utf8)), .outcomeUnknown(.notMeerkat(httpStatus: 502))),
        (StubServer.Reply(status: 200, body: Data("<html>Sign in</html>".utf8)), .outcomeUnknown(.notMeerkat(httpStatus: 200))),
    ])
    func anyOtherAnswerIsAFailure(_ reply: StubServer.Reply, _ failure: SendFailure) async throws {
        let server = StubServer { _ in reply }
        await #expect(throws: PasswordChangeError.failed(failure)) {
            try await server.client().changePassword(change())
        }
    }

    @Test func offlineSavesNothing() async throws {
        let server = StubServer { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: PasswordChangeError.failed(.notSaved(.unreachable(.notConnectedToInternet)))) {
            try await server.client().changePassword(change())
        }
    }

    /// `changePassword` takes only a `PasswordChange`, so what makes none sends no request.
    @Test(arguments: [
        ("", "new", "new", PasswordChange.Problem.incomplete),
        ("old", "", "", .incomplete),
        ("old", "new", "", .incomplete),
        ("old", "new", "new ", .confirmationDiffers),
        ("old", "old", "old", .sameAsCurrent),
    ])
    func whatTheAppCanCheckMakesNoChange(_ current: String, _ new: String, _ confirmation: String,
                                         _ problem: PasswordChange.Problem) {
        #expect(throws: problem) { try PasswordChange(current: current, new: new, confirmation: confirmation) }
    }

    @Test func aChangeNeverPrintsAPassword() throws {
        let change = try change(from: "hunter2-SECRET", to: "hunter3-SECRET")
        var dumped = ""
        dump(change, to: &dumped)
        for text in [String(describing: change), String(reflecting: change), "\(change)", dumped] {
            #expect(!text.contains("SECRET"))
        }
    }
}

@Suite @MainActor struct PasswordChangeSessionTests {
    private func model(_ store: InMemoryCredentialStore) -> AppModel {
        AppModel(store: store, snapshotFolder: Sample.temporaryFolder(), stubProtocols: [StubProtocol.self])
    }

    @Test func successKeepsTheSessionAndItsToken() async throws {
        let server = PasswordServer(password: "old password")
        let store = InMemoryCredentialStore(server.stub.credentials)
        let model = model(store)

        let message = await model.changePassword(
            try PasswordChange(current: "old password", new: "new password", confirmation: "new password"))

        #expect(message == nil)
        #expect(server.password == "new password")
        #expect(store.stored == server.stub.credentials)
        #expect(model.phase == .signedIn(server: server.stub.credentials.server))
    }

    @Test func aWrongCurrentPasswordIsNamedAndKeepsTheSession() async throws {
        let server = PasswordServer(password: "something else")
        let store = InMemoryCredentialStore(server.stub.credentials)
        let model = model(store)

        let message = await model.changePassword(
            try PasswordChange(current: "old password", new: "new password", confirmation: "new password"))

        #expect(message == "The current password is wrong.")
        #expect(store.stored == server.stub.credentials)
        #expect(model.phase == .signedIn(server: server.stub.credentials.server))
    }

    @Test func aWeakPasswordShowsTheServersReason() async throws {
        let server = PasswordServer(password: "old password")
        let message = await model(InMemoryCredentialStore(server.stub.credentials)).changePassword(
            try PasswordChange(current: "old password", new: "short", confirmation: "short"))
        #expect(message == PasswordServer.weak("The new password"))
        #expect(server.password == "old password")
    }
}
