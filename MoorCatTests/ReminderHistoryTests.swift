import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)
private let offline = MeerkatError.unreachable(.notConnectedToInternet)

private func weekly() -> [String: Any] {
    Fixture.reminder(7, owner: 3, message: "Water the plants", remindAt: "2026-12-01T00:00:00Z", recurrence: "weekly")
}

/// Alice's completions 21 and 22, and one of contact 4.
private func logged() -> [[String: Any]] {
    [
        Fixture.completion(21, of: 7, owner: 3, message: "Water the plants", at: "2026-12-10T09:00:00Z"),
        Fixture.completion(30, of: nil, owner: 4, message: "Not Alice's", at: "2026-12-11T09:00:00Z"),
        Fixture.completion(22, of: nil, owner: 3, message: "Return the book", at: "2026-12-12T21:14:15.123456789Z"),
    ]
}

private func isHistoryLoad(_ request: URLRequest) -> Bool {
    request.httpMethod == "GET" && StubServer.path(request) == "/api/v1/contacts/3/reminder-completions"
}

private func deletes(_ server: ReminderServer) -> [String] {
    server.requests.filter { $0.httpMethod == "DELETE" }.map { StubServer.path($0) }
}

/// True for the first matching request only.
private final class Once: Sendable {
    private let pending = Mutex(true)
    func take() -> Bool {
        pending.withLock { pending in
            defer { pending = false }
            return pending
        }
    }
}

@MainActor private func signedIn(_ server: ReminderServer) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func openHistory(_ server: ReminderServer) async throws -> ReminderHistory {
    try #require(await signedIn(server).reminderHistory(for: alice))
}

@MainActor private func wait(until condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    let met = condition()
    try #require(met)
}

@Suite struct ReminderCompletionClientTests {
    @Test func aContactsCompletionsComeNewestFirstWhateverTheReplysOrder() async throws {
        let server = StubServer { _ in
            StubServer.Reply(status: 200, body: Fixture.json(["completions": [
                Fixture.completion(1, of: 7, owner: 3, message: "a", at: "2026-12-10T09:00:00Z"),
                Fixture.completion(2, of: nil, owner: 3, message: "b", at: "2026-12-12T09:00:00Z"),
                Fixture.completion(3, of: 7, owner: 3, message: "c", at: "2026-12-10T09:00:00Z"),
            ]]))
        }
        let completions = try await server.client().reminderCompletions(of: alice)
        #expect(completions.map(\.id) == [2, 3, 1])
        #expect(completions.first?.message == "b")
        #expect(completions.first?.completedAt == WireTime.parse("2026-12-12T09:00:00Z"))
    }

    @Test func aReplyWithNoListIsAnErrorNotAnEmptyHistory() async throws {
        let server = StubServer { _ in StubServer.Reply(status: 200, body: Fixture.json(["message": "ok"])) }
        await #expect(throws: MeerkatError.unexpectedResponse(context: "completions")) {
            try await server.client().reminderCompletions(of: alice)
        }
    }

    @Test func aProxysErrorOnADeleteMayHaveLanded() async throws {
        let server = StubServer { _ in StubServer.Reply(status: 502, body: Data("<html>".utf8)) }
        await #expect(throws: SendFailure.outcomeUnknown(.notMeerkat(httpStatus: 502))) {
            try await server.client().deleteReminderCompletion(21)
        }
    }
}

@Suite @MainActor struct ReminderHistoryTests {
    @Test func theHistoryLoadsNewestFirst() async throws {
        let history = try await openHistory(ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]))
        #expect(history.loadState == .loading)

        await history.load()

        #expect(history.loadState == .loaded)
        #expect(history.completions.map(\.id) == [22, 21])
        #expect(history.completions.map(\.message) == ["Return the book", "Water the plants"])
    }

    @Test func onlyAContactTheSignedInSnapshotHoldsHasAHistory() async throws {
        let signedOut = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                                 stubProtocols: [StubProtocol.self])
        #expect(signedOut.reminderHistory(for: alice) == nil)
        let model = await signedIn(ReminderServer(reminders: [], contacts: [3]))
        #expect(model.reminderHistory(for: alice) != nil)
        #expect(model.reminderHistory(for: ContactID(rawValue: 99)) == nil)
    }

    @Test func aCompletedReminderShowsAfterAReload() async throws {
        let server = ReminderServer(reminders: [weekly()], contacts: [3])
        let model = await signedIn(server)
        let history = try #require(model.reminderHistory(for: alice))
        await history.load()
        #expect(history.completions.isEmpty)

        await model.completer(ReminderResource.self, 7)?.complete()
        await history.load()

        #expect(history.completions.map(\.message) == ["Water the plants"])
    }

    @Test func aDeleteRemovesTheRowHereAndOnTheServer() async throws {
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4])
        let history = try await openHistory(server)
        await history.load()

        await history.delete(21)

        #expect(history.deletion == .idle)
        #expect(history.completions.map(\.id) == [22])
        #expect(server.completionIDs == [30, 22])
        #expect(deletes(server) == ["/api/v1/reminder-completions/21"])
    }

    @Test func aRecordDeletedElsewhereLeavesTheListWithNoError() async throws {
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4])
        let history = try await openHistory(server)
        await history.load()
        try await server.client().deleteReminderCompletion(21)

        await history.delete(21)

        #expect(history.deletion == .idle)
        #expect(history.completions.map(\.id) == [22])
    }

    @Test func anOfflineDeleteKeepsTheRowAndTryAgainDeletesIt() async throws {
        let first = Once()
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            if request.httpMethod == "DELETE", first.take() { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let history = try await openHistory(server)
        await history.load()

        await history.delete(21)

        #expect(history.deletion == .failed(.notSaved(offline), 21))
        #expect(history.completions.map(\.id) == [22, 21])

        // As the alert's Try Again: the alert closes, then the same id goes again.
        history.dismiss()
        #expect(history.deletion == .idle)
        await history.delete(21)

        #expect(history.deletion == .idle)
        #expect(history.completions.map(\.id) == [22])
        #expect(server.completionIDs == [30, 22])
    }

    @Test func tryAgainAfterALostReplyEndsClean() async throws {
        let first = Once()
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "DELETE", first.take() { throw URLError(.networkConnectionLost) }
            return reply
        }
        let history = try await openHistory(server)
        await history.load()

        await history.delete(21)

        #expect(history.deletion == .failed(.outcomeUnknown(.unreachable(.networkConnectionLost)), 21))
        #expect(history.completions.map(\.id) == [22, 21], "the row waits for an answer")

        history.dismiss()
        await history.delete(21)

        #expect(history.deletion == .idle)
        #expect(history.completions.map(\.id) == [22])
    }

    @Test func oneDeleteRunsAtATime() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            if request.httpMethod == "DELETE" { release.wait() }
            return try meerkat(request)
        }
        let history = try await openHistory(server)
        await history.load()
        let delete = Task { await history.delete(21) }
        try await wait { history.deletion == .sending(21) }

        await history.delete(22)
        #expect(history.deletion == .sending(21))
        release.signal()
        await delete.value

        #expect(deletes(server) == ["/api/v1/reminder-completions/21"])
        #expect(history.completions.map(\.id) == [22])
    }

    @Test func aLoadInFlightDuringADeleteDoesNotBringTheRowBack() async throws {
        let release = DispatchSemaphore(value: 0)
        let holds = Mutex(false)
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            let reply = try meerkat(request)
            if isHistoryLoad(request), holds.withLock({ $0 }) { release.wait() }
            return reply
        }
        let history = try await openHistory(server)
        await history.load()
        holds.withLock { $0 = true }
        let reload = Task { await history.load() }
        try await wait { server.requests.filter(isHistoryLoad).count == 2 }

        await history.delete(21)
        release.signal()
        await reload.value

        #expect(history.loadState == .loaded)
        #expect(history.completions.map(\.id) == [22])
    }

    @Test(arguments: [true, false])
    func anOlderLoadsLateReplyChangesNothing(olderFails: Bool) async throws {
        let release = DispatchSemaphore(value: 0)
        let first = Once()
        let server = ReminderServer(reminders: [weekly()], completions: logged(), contacts: [3, 4]) { request, meerkat in
            let reply = try meerkat(request)
            if isHistoryLoad(request), first.take() {
                release.wait()
                if olderFails { throw URLError(.timedOut) }
            }
            return reply
        }
        let model = await signedIn(server)
        let history = try #require(model.reminderHistory(for: alice))
        let older = Task { await history.load() }
        try await wait { server.requests.contains(where: isHistoryLoad) }
        await model.completer(ReminderResource.self, 7)?.complete()
        await history.load()
        let newest = history.completions
        #expect(newest.count == 3)

        release.signal()
        await older.value

        #expect(history.completions == newest)
        #expect(history.loadState == .loaded)
    }

    @Test func aFailedFirstLoadSaysSoAndTryAgainLoads() async throws {
        let first = Once()
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            if isHistoryLoad(request), first.take() { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let history = try await openHistory(server)

        await history.load()
        #expect(history.loadState == .failed(offline))
        #expect(history.completions.isEmpty)

        await history.load()
        #expect(history.loadState == .loaded)
        #expect(history.completions.map(\.id) == [22, 21])
    }

    @Test func aFailedReloadKeepsTheRowsAndSaysSo() async throws {
        let isOffline = Mutex(false)
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            if isOffline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let history = try await openHistory(server)
        await history.load()
        isOffline.withLock { $0 = true }

        await history.load()

        #expect(history.loadState == .failed(offline))
        #expect(history.completions.map(\.id) == [22, 21])
    }

    @Test func aReloadKeepsTheRowsWhileItRuns() async throws {
        let release = DispatchSemaphore(value: 0)
        let holds = Mutex(false)
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            if isHistoryLoad(request), holds.withLock({ $0 }) { release.wait() }
            return try meerkat(request)
        }
        let history = try await openHistory(server)
        await history.load()
        holds.withLock { $0 = true }

        let reload = Task { await history.load() }
        try await wait { server.requests.filter(isHistoryLoad).count == 2 }

        #expect(history.completions.map(\.id) == [22, 21])
        release.signal()
        await reload.value
        #expect(history.completions.map(\.id) == [22, 21])
    }

    @Test func aCancelledLoadChangesNothingAndShowsNoError() async throws {
        let release = DispatchSemaphore(value: 0)
        let holds = Mutex(false)
        let server = ReminderServer(reminders: [], completions: logged(), contacts: [3, 4]) { request, meerkat in
            if isHistoryLoad(request), holds.withLock({ $0 }) { release.wait() }
            return try meerkat(request)
        }
        let history = try await openHistory(server)
        await history.load()
        holds.withLock { $0 = true }
        let reload = Task { await history.load() }
        try await wait { server.requests.filter(isHistoryLoad).count == 2 }

        reload.cancel()
        await reload.value
        release.signal()

        #expect(history.loadState == .loaded)
        #expect(history.completions.map(\.id) == [22, 21])
    }

    @Test func thePageListsTheNewestFiveUntilShowAll() async throws {
        let records = (1...7).map {
            Fixture.completion($0, of: 7, owner: 3, message: "Water the plants", at: "2026-12-0\($0)T09:00:00Z")
        }
        let history = try await openHistory(ReminderServer(reminders: [], completions: records, contacts: [3]))
        await history.load()

        #expect(listedCompletions(history.completions, showsAll: false).map(\.id) == [7, 6, 5, 4, 3])
        #expect(listedCompletions(history.completions, showsAll: true).map(\.id) == [7, 6, 5, 4, 3, 2, 1])
    }
}
