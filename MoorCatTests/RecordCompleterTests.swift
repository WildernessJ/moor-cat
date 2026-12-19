import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)

private func weekly(fromCompletion: Bool = false) -> [String: Any] {
    Fixture.reminder(7, owner: 3, message: "Call Ann", remindAt: "2026-12-01T00:00:00Z", recurrence: "weekly",
                     reoccurFromCompletion: fromCompletion)
}

private func once() -> [String: Any] {
    Fixture.reminder(8, owner: 3, message: "Return the book", remindAt: "2026-12-05T00:00:00Z")
}

@MainActor private func signedIn(_ server: ReminderServer, folder: URL = Sample.temporaryFolder()) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: folder,
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func reminders(of id: ContactID, in model: AppModel) -> [Reminder] {
    model.directory.page(for: id)?.person.details.reminders.reminders ?? []
}

@Suite @MainActor struct RecordCompleterTests {
    @Test func completingAOnceReminderRemovesItHereAndInTheSavedFile() async throws {
        let server = ReminderServer(reminders: [weekly(), once()], contacts: [3])
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server, folder: folder)
        let completer = try #require(model.completer(ReminderResource.self, 8))

        await completer.complete()

        #expect(completer.phase == .finished)
        #expect(completer.alert == nil)
        #expect(reminders(of: alice, in: model).map(\.id) == [7])
        let saved = await SnapshotFile(folder: folder).load(key: SnapshotKey(server.credentials))
        #expect(saved?.directory.page(for: alice)?.person.details.reminders.reminders.map(\.id) == [7])
    }

    @Test func completingAWeeklyReminderMovesItsRow() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3])
        let model = await signedIn(server)
        let completer = try #require(model.completer(ReminderResource.self, 7))

        await completer.complete()

        let moved = try #require(reminders(of: alice, in: model).first)
        #expect(moved.day > CalendarDay(.now, in: .gmt))
        #expect(server.reminder(7)?["remind_at"] == .string(moved.day.wireMidnight))
    }

    @Test func aReminderCompletedElsewhereShowsTheServersVersion() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3])
        let model = await signedIn(server)
        server.edit(7) { $0["remind_at"] = .string("2027-01-05T00:00:00Z") }
        let completer = try #require(model.completer(ReminderResource.self, 7))

        await completer.complete()

        #expect(completer.alert == .changed)
        #expect(reminders(of: alice, in: model).first?.day == CalendarDay(2027, 1, 5))
        #expect(server.posts.isEmpty)
    }

    @Test func aReminderDeletedElsewhereLeavesTheList() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3])
        let model = await signedIn(server)
        server.remove(7)
        let completer = try #require(model.completer(ReminderResource.self, 7))

        await completer.complete()

        #expect(completer.alert == .gone)
        #expect(reminders(of: alice, in: model).isEmpty)
    }

    @Test func tryAgainAfterAnUnknownOutcomeChecksBeforePostingAgain() async throws {
        let server = ReminderServer(reminders: [once()], contacts: [3]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
            return reply
        }
        let model = await signedIn(server)
        let completer = try #require(model.completer(ReminderResource.self, 8))

        await completer.complete()
        #expect(completer.alert == .outcomeUnknown(.unreachable(.networkConnectionLost)))
        #expect(completer.phase == .idle)
        #expect(reminders(of: alice, in: model).map(\.id) == [8], "the row stays until the outcome is known")

        await completer.complete()

        #expect(completer.phase == .finished)
        #expect(reminders(of: alice, in: model).isEmpty)
        #expect(server.posts.count == 1)
    }

    @Test func skippingAWeeklyReminderMovesItsRowWithoutLoggingACompletion() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3])
        let model = await signedIn(server)
        let completer = try #require(model.completer(ReminderResource.self, 7, .skip))

        await completer.complete()

        #expect(completer.phase == .finished)
        let moved = try #require(reminders(of: alice, in: model).first)
        #expect(moved.day > CalendarDay(.now, in: .gmt))
        #expect(server.reminder(7)?["remind_at"] == .string(moved.day.wireMidnight))
        #expect(server.completions.isEmpty)
    }

    @Test func skipIsOfferedOnlyForARepeatingReminder() async throws {
        let model = await signedIn(ReminderServer(reminders: [weekly(), once()], contacts: [3]))
        #expect(model.canComplete(ReminderResource.self, 7, .skip))
        #expect(!model.canComplete(ReminderResource.self, 8, .skip), "skipping a once reminder would delete it")
        #expect(model.completer(ReminderResource.self, 8, .skip) == nil)
        #expect(model.canComplete(ReminderResource.self, 8), "a once reminder can still be completed")
    }

    @Test(arguments: [(CompletionAction.complete, "Completed"), (.skip, "Skipped")])
    func aFailedPOSTsAlertNamesTheAction(action: CompletionAction, done: String) async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3]) { request, meerkat in
            if request.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let completer = try #require(model.completer(ReminderResource.self, 7, action))

        await completer.complete()

        let alert = try #require(completer.alert)
        #expect(alert.title(completer.action) == "Maybe Not \(done)")
        #expect(alert.message(noun: "reminder", completer.action).hasPrefix(
            "Moor Cat can't tell whether the server \(done.lowercased()) the reminder."))
        #expect(CompletionAlert.rejected("no").title(completer.action) == "Not \(done)")
    }

    @Test func completeIsOfferedForWhatTheSnapshotHolds() async throws {
        let model = await signedIn(ReminderServer(reminders: [weekly()], contacts: [3]))
        #expect(model.canComplete(ReminderResource.self, 7))
        #expect(!model.canComplete(ReminderResource.self, 99), "a reminder the snapshot doesn't hold")
    }

    @Test func aListStartsOneCompletionAtATime() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ReminderServer(reminders: [weekly(), once()], contacts: [3]) { request, meerkat in
            if request.httpMethod == "POST" { release.wait() }
            return try meerkat(request)
        }
        let model = await signedIn(server)

        let first = try #require(model.startCompleting(UInt(8), after: nil as RecordCompleter<ReminderResource>?))
        try await arrival(server) { $0.httpMethod == "POST" }
        let second = model.startCompleting(UInt(7), after: first)
        #expect(second === first, "a busy completion keeps the list's completer")
        release.signal()
        while first.isBusy { try await Task.sleep(for: .milliseconds(10)) }

        #expect(server.posts == ["/api/v1/reminders/8/complete"])
    }

    @Test func aCompletionThatFinishesAfterSignOutChangesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ReminderServer(reminders: [once()], contacts: [3]) { request, meerkat in
            if request.httpMethod == "POST" { release.wait() }
            return try meerkat(request)
        }
        let other = ReminderServer(reminders: [once()], contacts: [3])
        let model = await signedIn(server)
        let completer = try #require(model.completer(ReminderResource.self, 8))
        let completion = Task { await completer.complete() }
        try await arrival(server) { $0.httpMethod == "POST" }

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await completion.value

        #expect(completer.phase == .finished)
        #expect(server.reminder(8) == nil)
        #expect(reminders(of: alice, in: model).map(\.id) == [8], "the other account keeps its reminder 8")
    }

    @Test func signedOutCannotComplete() {
        let model = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        #expect(!model.canComplete(ReminderResource.self, 8))
        #expect(model.completer(ReminderResource.self, 8) == nil)
    }
}

@Suite @MainActor struct ReminderEditorTests {
    @Test func aNewReminderOnAContactShowsThereAndEditingTurnsItsFlagsOff() async throws {
        let server = ReminderServer(reminders: [], contacts: [3])
        let model = await signedIn(server)
        let composer = try #require(model.editor(EditTarget<ReminderResource>.new(in: alice)))
        #expect(!composer.canSave, "an empty message can't be saved")
        composer.draft.message = "Send the photos"
        composer.draft.recurrence = .monthly
        await composer.save()
        let created = try #require(reminders(of: alice, in: model).first)
        #expect(created.message == "Send the photos")
        #expect(created.byMail && created.reoccursFromCompletion, "Meerkat's defaults")

        let editor = try #require(model.editor(EditTarget<ReminderResource>.existing(created.id)))
        await editor.open()
        editor.draft.byMail = false
        editor.draft.countsFromCompletion = false
        await editor.save()

        let edited = try #require(reminders(of: alice, in: model).first)
        #expect(!edited.byMail && !edited.reoccursFromCompletion)
        #expect(server.reminder(created.id)?["by_mail"] == .bool(false))
    }
}

/// Waits for a request the stub is holding.
@MainActor private func arrival(_ server: ReminderServer, _ matches: (URLRequest) -> Bool) async throws {
    for _ in 0..<500 where !server.requests.contains(where: matches) {
        try await Task.sleep(for: .milliseconds(10))
    }
    let arrived = server.requests.contains(where: matches)
    try #require(arrived)
}
