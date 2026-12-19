import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)
private let july4 = PartialDate(meerkat: "1990-07-04")!

/// The next July 4 after the user's today, worked out from the rule, not from the app's code.
private func nextJuly4() -> CalendarDay {
    let today = CalendarDay(.now, in: .current)
    return CalendarDay((today.month, today.day) < (7, 4) ? today.year : today.year + 1, 7, 4)
}

/// Contact 3's yearly reminder on July 4, as the web app's switch makes it.
private func birthdayReminder(_ id: Int = 7, on day: String = "2027-07-04T00:00:00Z") -> [String: Any] {
    Fixture.reminder(id, owner: 3, message: "Birthday of Ann Smith", remindAt: day, recurrence: "yearly",
                     byMail: true, reoccurFromCompletion: false)
}

private func other() -> [String: Any] {
    Fixture.reminder(8, owner: 3, message: "Return the book", remindAt: "2027-07-04T00:00:00Z")
}

@MainActor private func signedIn(_ stub: StubServer) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(stub.credentials), snapshotFolder: Sample.temporaryFolder(),
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func reminders(of id: ContactID, in model: AppModel) -> [Reminder] {
    model.directory.page(for: id)?.person.details.reminders.reminders ?? []
}

private func writes(_ requests: [URLRequest]) -> [String] {
    requests.filter { $0.httpMethod != "GET" }.map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
}

@Suite @MainActor struct BirthdayReminderSwitchTests {
    @Test func switchingOnMakesTheWebAppsYearlyReminder() async throws {
        let server = ReminderServer(reminders: [other()], contacts: [3])
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))

        await writer.setReminder(true, birthday: july4, name: "Ann Smith")

        #expect(writer.alert == nil)
        let post = try #require(server.requests.first { $0.httpMethod == "POST" })
        #expect(StubServer.path(post) == "/api/v1/contacts/3/reminders")
        #expect(ReminderServer.body(post) == [
            "message": .string("Birthday of Ann Smith"), "remind_at": .string(nextJuly4().wireMidnight),
            "recurrence": .string("yearly"), "by_mail": .bool(true), "reoccur_from_completion": .bool(false),
            "contact_id": .integer(3),
        ])
        let shown = reminders(of: alice, in: model)
        #expect(BirthdayReminder.find(in: shown, for: july4)?.day == nextJuly4(), "the page's switch reads it")
    }

    @Test func switchingOnWhenTheServerHoldsOneAlreadyPostsNothing() async throws {
        let server = ReminderServer(reminders: [], contacts: [3])
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))
        _ = try await server.client().create(ReminderResource.self,
                                             BirthdayReminder.newDraft(for: july4, name: "Ann Smith",
                                                                       today: CalendarDay(.now, in: .current)),
                                             in: alice, knownKeys: [])
        let before = server.requests.count

        await writer.setReminder(true, birthday: july4, name: "Ann Smith")

        #expect(writes(Array(server.requests.dropFirst(before))).isEmpty)
        #expect(reminders(of: alice, in: model).count == 1, "the server's reminder now shows")
    }

    @Test func switchingOffDeletesTheBirthdayReminderOnly() async throws {
        let server = ReminderServer(reminders: [birthdayReminder(), other()], contacts: [3])
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))

        await writer.setReminder(false, birthday: july4, name: "Ann Smith")

        #expect(writer.alert == nil)
        #expect(writes(server.requests) == ["DELETE /api/v1/reminders/7"])
        #expect(server.reminder(7) == nil && server.reminder(8) != nil)
        #expect(reminders(of: alice, in: model).map(\.id) == [8])
    }

    @Test func aReminderChangedOnTheServerIsLeftAloneAndShown() async throws {
        let server = ReminderServer(reminders: [birthdayReminder()], contacts: [3]) { request, meerkat in
            let reply = try meerkat(request)
            // Someone edits the message between the list and the write's own check.
            guard StubServer.path(request) == "/api/v1/reminders/7", request.httpMethod == "GET" else { return reply }
            var record = try JSONDecoder().decode(JSONObject.self, from: reply.body)
            record["message"] = .string("Ann's party")
            return .init(status: 200, body: encode(record))
        }
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))

        await writer.setReminder(false, birthday: july4, name: "Ann Smith")

        #expect(writer.alert == .changed(.remove(birthday: july4)))
        #expect(writes(server.requests).isEmpty)
        #expect(reminders(of: alice, in: model).map(\.message) == ["Ann's party"])
    }

    @Test func aFailedReadOffersTryAgainWhichFinishesTheJob() async throws {
        let failing = Failing()
        let server = ReminderServer(reminders: [birthdayReminder()], contacts: [3]) { request, meerkat in
            if StubServer.path(request) == "/api/v1/contacts/3/reminders", failing.take() {
                throw URLError(.notConnectedToInternet)
            }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))

        await writer.setReminder(false, birthday: july4, name: "Ann Smith")
        #expect(writer.alert == .failed(.unreachable(.notConnectedToInternet), .remove(birthday: july4)))
        #expect(server.reminder(7) != nil)

        await writer.retry()

        #expect(writer.alert == nil)
        #expect(server.reminder(7) == nil)
        #expect(reminders(of: alice, in: model).isEmpty)
    }

    @Test func signedOutMakesNoWriter() {
        let model = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        #expect(model.birthdayReminderWriter(for: alice) == nil)
    }
}

/// Fails the first request it is asked about, then lets every other through.
private final class Failing: Sendable {
    private let armed = Mutex(true)
    func take() -> Bool { armed.withLock { armed in defer { armed = false }; return armed } }
}
