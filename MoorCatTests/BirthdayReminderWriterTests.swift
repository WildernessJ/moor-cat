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

        await writer.retry(try #require(writer.alert).action).value

        #expect(writer.alert == nil)
        #expect(server.reminder(7) == nil)
        #expect(reminders(of: alice, in: model).isEmpty)
    }

    /// SwiftUI sets the alert's binding to false, which clears `alert`, before Try Again's action
    /// runs (#136). Try Again must still send the write.
    @Test func tryAgainWorksAfterTheAlertBindingClearsTheAlert() async throws {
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
        let shown = try #require(writer.alert)
        writer.alert = nil

        let again = writer.retry(shown.action)
        #expect(writer.isBusy, "the page's next question waits for it")
        await again.value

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

/// Contact 3, Ann Smith, born on July 4, holding `reminders`: Meerkat's contact endpoints, with the
/// reminder routes handed to `reminders`.
private func annServer(_ reminders: ReminderServer, holding held: [[String: Any]]) -> ContactServer {
    ContactServer(contacts: [Fixture.contact(3, "Ann", birthday: "1990-07-04", details: ["reminders": held])]) {
        request, meerkat in
        StubServer.path(request).contains("reminders") ? try reminders.respond(request) : try meerkat(request)
    }
}

/// Saves `birthday` through the contact editor, then does what the contact page does when its
/// editor sheet finishes a save.
@MainActor private func saveBirthday(_ birthday: PartialDate?, in model: AppModel) async throws {
    let editor = try #require(model.editor(EditTarget<ContactResource>.existing(alice)))
    await editor.open()
    editor.draft.birthday = birthday
    await editor.save()
    try #require(editor.phase == .finished)
    let change = try #require(editor.birthdayChange)
    let writer = try #require(model.birthdayReminderWriter(for: alice))
    await writer.follow(change)
    #expect(writer.alert == nil)
}

@Suite @MainActor struct BirthdayEditTests {
    @Test func aChangedBirthdayMovesItsReminderAndNothingElse() async throws {
        let table = ReminderServer(reminders: [birthdayReminder(), other()])
        let server = annServer(table, holding: [birthdayReminder(), other()])
        let model = await signedIn(server.stub)
        let before = try #require(table.reminder(7))
        let sept1 = PartialDate(meerkat: "1990-09-01")!
        let today = CalendarDay(.now, in: .current)
        let nextSept1 = CalendarDay((today.month, today.day) < (9, 1) ? today.year : today.year + 1, 9, 1)

        try await saveBirthday(sept1, in: model)

        var expected = before
        expected["remind_at"] = .string(nextSept1.wireMidnight)
        var after = try #require(table.reminder(7))
        after["UpdatedAt"] = before["UpdatedAt"]
        #expect(after == expected, "only the day moved")
        #expect(table.reminder(8)?["remind_at"] == .string("2027-07-04T00:00:00Z"), "not a birthday reminder")
        #expect(reminders(of: alice, in: model).first { $0.id == 7 }?.day == nextSept1)
    }

    @Test func aYearOnlyChangeMovesAReminderToTheNextOccurrence() async throws {
        let later = CalendarDay(nextJuly4().year + 2, 7, 4).wireMidnight
        let table = ReminderServer(reminders: [birthdayReminder(on: later), other()])
        let server = annServer(table, holding: [birthdayReminder(on: later), other()])
        let model = await signedIn(server.stub)
        let before = try #require(table.reminder(7))
        let start = server.requests.count

        try await saveBirthday(PartialDate(meerkat: "1991-07-04")!, in: model)

        #expect(server.requests.dropFirst(start).map { "\($0.httpMethod ?? "") \(StubServer.path($0))" }
            .filter { $0.contains("reminders") } == [
                "GET /api/v1/contacts/3/reminders", "GET /api/v1/reminders/7", "PUT /api/v1/reminders/7",
            ])
        var expected = before
        expected["remind_at"] = .string(nextJuly4().wireMidnight)
        var after = try #require(table.reminder(7))
        after["UpdatedAt"] = before["UpdatedAt"]
        #expect(after == expected, "only the day moved")
        #expect(reminders(of: alice, in: model).first { $0.id == 7 }?.day == nextJuly4())
    }

    @Test func aYearOnlyChangeLeavesAReminderOnTheNextOccurrence() async throws {
        let table = ReminderServer(reminders: [birthdayReminder(on: nextJuly4().wireMidnight)])
        let server = annServer(table, holding: [birthdayReminder(on: nextJuly4().wireMidnight)])
        let model = await signedIn(server.stub)

        try await saveBirthday(PartialDate(meerkat: "--07-04")!, in: model)

        #expect(writes(server.requests) == ["PUT /api/v1/contacts/3"])
    }

    @Test func aClearedBirthdayDeletesItsReminder() async throws {
        let table = ReminderServer(reminders: [birthdayReminder(), other()])
        let server = annServer(table, holding: [birthdayReminder(), other()])
        let model = await signedIn(server.stub)

        try await saveBirthday(nil, in: model)

        #expect(table.reminder(7) == nil)
        #expect(table.reminder(8) != nil)
        #expect(reminders(of: alice, in: model).map(\.id) == [8])
    }
}

@Suite @MainActor struct BirthdayFollowTests {
    @Test func aBirthdayWithNoReminderSendsNoWrite() async throws {
        let server = ReminderServer(reminders: [other()], contacts: [3])
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))
        let before = server.requests.count

        await writer.follow(try #require(BirthdayChange(from: july4, to: nil)))

        #expect(writer.alert == nil)
        #expect(server.requests.dropFirst(before).map { StubServer.path($0) } == ["/api/v1/contacts/3/reminders"])
        #expect(server.reminder(8) != nil)
    }

    @Test func aMoveReadsTheListAndTheReminderBeforeItsPUT() async throws {
        let server = ReminderServer(reminders: [birthdayReminder()], contacts: [3])
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))
        let before = server.requests.count

        await writer.follow(try #require(BirthdayChange(from: july4, to: PartialDate(meerkat: "--09-01"))))

        #expect(server.requests.dropFirst(before).map { "\($0.httpMethod ?? "") \(StubServer.path($0))" } == [
            "GET /api/v1/contacts/3/reminders", "GET /api/v1/reminders/7", "PUT /api/v1/reminders/7",
        ])
    }

    @Test func aMoveChangedOnTheServerIsLeftAloneWithTheFollowsText() async throws {
        let server = ReminderServer(reminders: [birthdayReminder()], contacts: [3]) { request, meerkat in
            let reply = try meerkat(request)
            guard StubServer.path(request) == "/api/v1/reminders/7", request.httpMethod == "GET" else { return reply }
            var record = try JSONDecoder().decode(JSONObject.self, from: reply.body)
            record["by_mail"] = .bool(false)
            return .init(status: 200, body: encode(record))
        }
        let model = await signedIn(server.stub)
        let writer = try #require(model.birthdayReminderWriter(for: alice))
        let change = try #require(BirthdayChange(from: july4, to: PartialDate(meerkat: "1990-09-01")))

        await writer.follow(change)

        #expect(writer.alert == .changed(.follow(change)))
        #expect(writes(server.requests).isEmpty)
        #expect(writer.alert?.message.hasPrefix("The birthday was saved, but its reminder was not moved.") == true)
    }
}

/// Contact 3, Ann Smith, and a new contact's reminder routes, with `middleware` in front of them.
private func newContactServer(_ middleware: ReminderServer.Middleware? = nil) -> ContactServer {
    let table = ReminderServer(reminders: [])
    return ContactServer(contacts: [Fixture.contact(3, "Ann")]) { request, meerkat in
        guard StubServer.path(request).contains("reminders") else { return try meerkat(request) }
        return try middleware?(request, table.respond) ?? table.respond(request)
    }
}

/// Creates Grace Hopper, born on July 4, through the contact editor, then does what the contact list
/// does when the sheet finishes with the birthday reminder switch on. Returns the writer at work.
@MainActor private func createGrace(in model: AppModel, addsReminder: Bool) async throws -> BirthdayReminderWriter? {
    let editor = try #require(model.editor(EditTarget<ContactResource>.new(in: NoParent())))
    editor.draft.firstName = "Grace"
    editor.draft.lastName = "Hopper"
    editor.draft.birthday = july4
    await editor.save()
    let id = try #require(editor.savedKey)
    guard addsReminder else { return nil }
    let person = try #require(model.directory.person(id))
    let birthday = try #require(person.birthday)
    let writer = try #require(model.birthdayReminderWriter(for: id))
    await writer.addAfterCreate(birthday: birthday, name: person.firstLastName)
    return writer
}

private let grace = ContactID(rawValue: 4)

@Suite @MainActor struct NewContactBirthdayReminderTests {
    @Test func theSwitchOnPostsTheWebAppsReminderAfterTheContact() async throws {
        let server = newContactServer()
        let model = await signedIn(server.stub)

        let writer = try await createGrace(in: model, addsReminder: true)

        #expect(writer?.alert == nil)
        #expect(server.writes == ["POST /api/v1/contacts", "POST /api/v1/contacts/4/reminders"])
        let post = try #require(server.requests.last { $0.httpMethod == "POST" })
        #expect(ReminderServer.body(post) == [
            "message": .string("Birthday of Grace Hopper"), "remind_at": .string(nextJuly4().wireMidnight),
            "recurrence": .string("yearly"), "by_mail": .bool(true), "reoccur_from_completion": .bool(false),
            "contact_id": .integer(4),
        ])
        #expect(BirthdayReminder.find(in: reminders(of: grace, in: model), for: july4)?.day == nextJuly4(),
                "the new contact's page reads it")
    }

    @Test func theSwitchOffSendsNoReminderRequest() async throws {
        let server = newContactServer()
        let model = await signedIn(server.stub)

        _ = try await createGrace(in: model, addsReminder: false)

        #expect(server.writes == ["POST /api/v1/contacts"])
        #expect(!server.requests.contains { StubServer.path($0).contains("reminders") })
    }

    @Test func aFailedReminderLeavesTheContactCreatedAndSaysSo() async throws {
        let failing = Failing()
        let server = newContactServer { request, meerkat in
            if request.httpMethod == "POST", failing.take() { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)

        let writer = try #require(try await createGrace(in: model, addsReminder: true))

        let action = BirthdayReminderAction.addAfterCreate(birthday: july4, name: "Grace Hopper")
        #expect(writer.alert == .failed(.unreachable(.notConnectedToInternet), action))
        #expect(writer.alert?.title == "Birthday Reminder Not Added")
        #expect(writer.alert?.message.hasPrefix("The contact was created, but its birthday reminder was not added.")
            == true)
        #expect(server.contact(4) != nil && model.directory.person(grace) != nil)
        #expect(server.writes == ["POST /api/v1/contacts", "POST /api/v1/contacts/4/reminders"])

        await writer.retry(try #require(writer.alert).action).value

        #expect(writer.alert == nil)
        #expect(reminders(of: grace, in: model).count == 1)
        #expect(server.writes.filter { $0 == "POST /api/v1/contacts" }.count == 1, "the contact is not created again")
    }

    @Test func everyAlertAfterTheCreateSaysTheContactWasCreated() {
        let action = BirthdayReminderAction.addAfterCreate(birthday: july4, name: "Grace Hopper")
        let rejected = BirthdayReminderAlert.rejected("remind_at is invalid", action)
        #expect(rejected.title == "Birthday Reminder Not Added")
        #expect(rejected.message == "The contact was created, but its birthday reminder was not added. "
            + "The server refused the birthday reminder: remind_at is invalid")
        let unknown = BirthdayReminderAlert.outcomeUnknown(.unreachable(.timedOut), action)
        #expect(unknown.title == "Birthday Reminder Maybe Not Added")
        #expect(unknown.message.hasPrefix("The contact was created. Moor Cat can't tell whether the server added "
            + "the birthday reminder. Try Again checks first."))
    }
}
