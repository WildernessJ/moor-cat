import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Stored = FieldSettingsServer.Stored

@Suite @MainActor struct FieldSettingsEditorTests {
    private func signedIn(_ server: FieldSettingsServer) async -> AppModel {
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        return model
    }

    /// Until `condition` holds, for at most five seconds.
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    @Test func aChangeShowsAtOnceAndThenLands() async throws {
        let server = FieldSettingsServer(Stored(enabled: ["phones", "note"], names: ["Pet"]))
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)

        editor.change(.field(.role, on: true))

        #expect(model.fieldSettings.enabled == [.phones, .role])
        #expect(model.snapshot?.fieldSettings.enabled == [.phones], "not landed yet")
        await editor.sending?.value
        #expect(editor.phase == .idle)
        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.phones, .role], customFieldNames: ["Pet"]))
        #expect(server.stored.enabled == ["phones", "note", "role"])
    }

    @Test func eachKindOfChangeLandsOnlyItsSetting() async throws {
        let server = FieldSettingsServer(Stored(enabled: ["phones"], names: ["Pet"]))
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)

        editor.change(.hidesEmpty(true))
        await editor.sending?.value
        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.phones], customFieldNames: ["Pet"], hidesEmpty: true))

        editor.change(.customFields(.rename("Pet", to: "Pets")))
        await editor.sending?.value
        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.phones], customFieldNames: ["Pets"], hidesEmpty: true))
    }

    @Test func quickChangesGoOutOneAtATimeInOrder() async throws {
        let server = FieldSettingsServer(Stored(enabled: ["phones"]))
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)

        editor.change(.field(.phones, on: false))
        editor.change(.field(.emails, on: true))
        editor.change(.customFields(.add("Pet")))

        #expect(model.fieldSettings == FieldSettings(enabled: [.emails], customFieldNames: ["Pet"]))
        await editor.sending?.value
        #expect(server.writes == [
            #"enabled-contact-fields {"fields":[]}"#, #"enabled-contact-fields {"fields":["emails"]}"#,
            #"custom-fields {"names":["Pet"]}"#,
        ])
        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.emails], customFieldNames: ["Pet"]))
    }

    /// The screen's copy is old: the web app turned a field on and added a name since.
    @Test func aChangeKeepsWhatAnotherClientChanged() async throws {
        let edited = Mutex(false)
        let server = FieldSettingsServer(Stored(enabled: ["phones"])) { request, meerkat in
            if request.httpMethod == "GET", StubServer.path(request).hasSuffix("/users/me"), edited.withLock({ $0 }) {
                return .init(status: 200, body: Fixture.user(enabledFields: ["phones", "gender"]))
            }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        edited.withLock { $0 = true }

        model.fieldSettingsEditor?.change(.field(.role, on: true))
        await model.fieldSettingsEditor?.sending?.value

        #expect(server.writes == [#"enabled-contact-fields {"fields":["phones","gender","role"]}"#])
        #expect(model.snapshot?.fieldSettings.enabled == [.phones, .gender, .role])
    }

    @Test func afterAFailureTryAgainSendsTheFailedAndLaterChanges() async throws {
        let offline = Mutex(false)
        let server = FieldSettingsServer(Stored(enabled: ["phones"])) { request, meerkat in
            if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)
        offline.withLock { $0 = true }

        let changes: [FieldSettingsChange] = [.field(.role, on: true), .hidesEmpty(true)]
        for change in changes { editor.change(change) }
        await editor.sending?.value

        #expect(editor.phase == .failed(.notSaved(.unreachable(.notConnectedToInternet)), unsent: changes))
        #expect(server.writes.isEmpty)
        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.phones], customFieldNames: []))

        // As the alert's Try Again: the alert closes, then the same changes go again.
        offline.withLock { $0 = false }
        editor.dismiss()
        editor.send(changes)
        await editor.sending?.value

        #expect(editor.phase == .idle)
        #expect(model.snapshot?.fieldSettings == FieldSettings(enabled: [.phones, .role], customFieldNames: [], hidesEmpty: true))
    }

    @Test func givingUpShowsTheServersSettingsAgain() async throws {
        let server = FieldSettingsServer(Stored(enabled: ["phones"])) { request, meerkat in
            if request.httpMethod == "PATCH" {
                return .init(status: 500, body: Fixture.error("DATABASE_ERROR", "update user"))
            }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)
        editor.change(.field(.phones, on: false))
        editor.change(.customFields(.add("Pet")))
        await editor.sending?.value
        #expect(model.fieldSettings == FieldSettings(enabled: [], customFieldNames: ["Pet"]), "the alert still asks")

        editor.dismiss()

        #expect(model.fieldSettings == FieldSettings(enabled: [.phones], customFieldNames: []))
        #expect(server.writes.count == 1, "the later change was not sent")
    }

    @Test func tryAgainAfterALostReplyLandsWithoutASecondPatch() async throws {
        let lost = Mutex(true)
        let server = FieldSettingsServer(Stored(names: ["Pet", "Shirt size"])) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "PATCH", lost.withLock({ first in defer { first = false }; return first }) {
                throw URLError(.networkConnectionLost)
            }
            return reply
        }
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)
        let rename = FieldSettingsChange.customFields(.rename("Pet", to: "Pets"))

        editor.change(rename)
        await editor.sending?.value
        #expect(editor.phase == .failed(.outcomeUnknown(.unreachable(.networkConnectionLost)), unsent: [rename]))
        #expect(model.snapshot?.fieldSettings.customFieldNames == ["Pet", "Shirt size"])

        editor.dismiss()
        editor.send([rename])
        await editor.sending?.value

        #expect(model.snapshot?.fieldSettings.customFieldNames == ["Pets", "Shirt size"])
        #expect(server.writes.count == 1)
    }

    @Test func aChangeThatFinishesAfterSignOutChangesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = FieldSettingsServer(Stored(enabled: ["phones"])) { request, meerkat in
            if request.httpMethod == "PATCH" { release.wait() }
            return try meerkat(request)
        }
        let other = FieldSettingsServer(Stored(enabled: ["emails"]))
        let model = await signedIn(server)
        let editor = try #require(model.fieldSettingsEditor)
        editor.change(.field(.role, on: true))
        try await wait { !server.writes.isEmpty }

        model.signOut()
        #expect(model.fieldSettingsEditor == nil)
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await editor.sending?.value

        #expect(server.stored.enabled == ["phones", "role"])
        #expect(model.snapshot?.fieldSettings.enabled == [.emails])
        #expect(model.fieldSettings.enabled == [.emails])
        #expect(model.fieldSettingsEditor != nil)
    }

    /// The refresh read the settings before the change, so its copy of them is old.
    @Test func aRefreshInFlightDoesNotUndoAChange() async throws {
        let release = DispatchSemaphore(value: 0)
        let blocks = Mutex(false)
        let server = FieldSettingsServer(Stored(enabled: ["phones"])) { request, meerkat in
            if StubServer.path(request).hasSuffix("/contacts"), blocks.withLock({ $0 }) { release.wait() }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        blocks.withLock { $0 = true }
        let before = server.stub.requests.count
        let refresh = Task { await model.refresh() }
        try await wait { server.stub.requests.count == before + 2 }

        model.fieldSettingsEditor?.change(.hidesEmpty(true))
        await model.fieldSettingsEditor?.sending?.value
        #expect(model.isRefreshing)
        release.signal()
        await refresh.value

        #expect(model.snapshot?.fieldSettings.hidesEmpty == true)
    }

    @Test func aHiddenSectionAndTheUsersContactShowAtOnceAndLand() async throws {
        let server = FieldSettingsServer(Stored(release: .v2, enabled: ["phones"], hiddenTabs: ["gifts"]))
        let model = await signedIn(server)
        let me = ContactID(rawValue: 1)
        #expect(model.fieldSettings == FieldSettings(enabled: [.phones], customFieldNames: [], on: .v2))

        model.fieldSettingsEditor?.change(.tab(.employmentHistory, on: false))
        model.fieldSettingsEditor?.change(.selfContact(me))
        let changed = FieldSettings(enabled: [.phones], customFieldNames: [], on: .v2, hiding: [.employmentHistory], me: me)
        #expect(model.fieldSettings == changed)
        await model.fieldSettingsEditor?.sending?.value

        #expect(model.snapshot?.fieldSettings == changed)
        #expect(server.stored.hiddenTabs == ["gifts", "employment_history"])
        #expect(server.stored.selfContact == 1)
    }

    @Test func aServerWithoutAnniversariesNeverTurnsTheFieldOn() async throws {
        let server = FieldSettingsServer(Stored(release: .v2))
        let model = await signedIn(server)

        model.fieldSettingsEditor?.change(.field(.role, on: true))
        await model.fieldSettingsEditor?.sending?.value

        let settings = try #require(model.snapshot?.fieldSettings)
        #expect(server.stored.enabled?.contains("anniversary") == false)
        #expect(settings.enabled == FieldSettings.default.enabled.union([.role, .note]).subtracting([.anniversary]))
        #expect(settings.release == .v2)
    }

    @Test func signedOutThereIsNoEditor() {
        let model = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        #expect(model.fieldSettingsEditor == nil)
        #expect(model.fieldSettings == .default)
    }
}
