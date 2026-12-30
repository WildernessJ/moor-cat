import Foundation
import Observation

/// What a contact page asks of its birthday reminder.
enum BirthdayReminderAction: Equatable, Sendable {
    /// A birthday edit was saved: move the old birthday's reminder, or delete it when cleared.
    case follow(BirthdayChange)
    /// The switch turned on: make the birthday's reminder, unless the server already holds one.
    case add(birthday: PartialDate, name: String)
    /// The new-contact form's switch was on: `add`, for the contact just created.
    case addAfterCreate(birthday: PartialDate, name: String)
    /// The switch turned off: delete the birthday's reminder.
    case remove(birthday: PartialDate)
}

/// What the page tells the user after an action that didn't land. Each keeps its action for the
/// text and for Try Again.
enum BirthdayReminderAlert: Equatable, Sendable {
    /// The reminder changed on the server since the list was read; nothing was written, and the
    /// page shows the server's version.
    case changed(BirthdayReminderAction)
    case rejected(String, BirthdayReminderAction)
    /// Nothing was written; Try Again repeats the action.
    case failed(MeerkatError, BirthdayReminderAction)
    /// The write may have landed. Try Again reads the reminders before it writes again.
    case outcomeUnknown(MeerkatError, BirthdayReminderAction)

    var action: BirthdayReminderAction {
        switch self {
        case .changed(let action), .rejected(_, let action), .failed(_, let action), .outcomeUnknown(_, let action):
            action
        }
    }
}

/// A contact's birthday reminder, kept the way Meerkat's web app keeps it. Only
/// `AppModel.birthdayReminderWriter(for:)` makes one. Every action reads the contact's reminders
/// fresh and picks the birthday reminder there, never from the snapshot (ADR-0004), so running one
/// again converges: Try Again after any failure is the same action. Actions run one after another.
@MainActor
@Observable
final class BirthdayReminderWriter {
    typealias Failure = WriteFailure<ReminderResource>

    let contact: ContactID
    var alert: BirthdayReminderAlert?
    var isBusy: Bool { running > 0 }
    /// The action being sent, so the switch shows where it is going.
    private(set) var current: BirthdayReminderAction?

    private var running = 0
    private var last: Task<Void, Never>?
    private let client: MeerkatClient
    private let land: @MainActor (RecordChange<OwnedReminder>) async -> Void

    init(contact: ContactID, client: MeerkatClient,
         land: @escaping @MainActor (RecordChange<OwnedReminder>) async -> Void) {
        self.contact = contact
        self.client = client
        self.land = land
    }

    /// After a saved birthday edit, as the web app does after its own.
    func follow(_ change: BirthdayChange) async {
        await run(.follow(change))
    }

    /// The switch. `name` is the contact's first and last name, for the new reminder's message.
    func setReminder(_ on: Bool, birthday: PartialDate, name: String) async {
        await run(on ? .add(birthday: birthday, name: name) : .remove(birthday: birthday))
    }

    /// After a new contact was created with the form's switch on, as the web app does after its own.
    func addAfterCreate(birthday: PartialDate, name: String) async {
        await run(.addAfterCreate(birthday: birthday, name: name))
    }

    /// Try Again. The alert passes its own action: SwiftUI clears `alert` through the alert's
    /// binding before the button's action runs (#136). Busy before it returns, so the page never sees
    /// a moment with no alert and no work between the two and starts its next question (#188).
    @discardableResult
    func retry(_ action: BirthdayReminderAction) -> Task<Void, Never> {
        start(action)
    }

    private func run(_ action: BirthdayReminderAction) async {
        await start(action).value
    }

    /// Waits for the action before, so two actions never pick from the same stale list.
    private func start(_ action: BirthdayReminderAction) -> Task<Void, Never> {
        running += 1
        let previous = last
        let task = Task {
            await previous?.value
            await perform(action)
            running -= 1
        }
        last = task
        return task
    }

    private func perform(_ action: BirthdayReminderAction) async {
        alert = nil
        current = action
        defer { current = nil }
        let today = CalendarDay(.now, in: .current)
        do throws(Failure) {
            let copies = try await reminders()
            let held = copies.map(\.value.reminder)
            let copy = { (reminder: Reminder?) in reminder.flatMap { found in copies.first { $0.key == found.id } } }
            switch action {
            case .follow(let change):
                switch change.step(for: held, today: today) {
                case .move(let reminder, let day)?:
                    guard let base = copy(reminder) else { break }
                    var draft = ReminderResource.draft(of: base.value)
                    draft.day = day
                    let saved = try await client.update(base, to: draft)
                    await land(.saved(saved.value))
                case .delete(let reminder)?:
                    if let base = copy(reminder) { try await delete(base) }
                case nil:
                    break
                }
            case .add(let birthday, let name), .addAfterCreate(let birthday, let name):
                if let found = copy(BirthdayReminder.find(in: held, for: birthday)) {
                    await land(.saved(found.value))
                } else {
                    let draft = BirthdayReminder.newDraft(for: birthday, name: name, today: today)
                    let created = try await client.create(ReminderResource.self, draft, in: contact,
                                                          knownKeys: Set(copies.map(\.key)))
                    await land(.saved(created.value))
                }
            case .remove(let birthday):
                if let found = copy(BirthdayReminder.find(in: held, for: birthday)) { try await delete(found) }
            }
        } catch {
            await show(error, after: action)
        }
    }

    private func reminders() async throws(Failure) -> [ServerCopy<ReminderResource>] {
        do throws(MeerkatError) {
            return try await client.reminders(of: contact)
        } catch {
            throw .notSaved(error)
        }
    }

    private func delete(_ copy: ServerCopy<ReminderResource>) async throws(Failure) {
        try await client.delete(copy)
        await land(.deleted(copy.value))
    }

    private func show(_ failure: Failure, after action: BirthdayReminderAction) async {
        switch failure {
        case .changedOnServer(let latest):
            await land(.saved(latest.value))
            alert = .changed(action)
        // The reminder went between the list and the write, or the contact is gone. Try Again reads again.
        case .gone:
            alert = .failed(.notFound, action)
        case .rejected(let message):
            alert = .rejected(message, action)
        case .notSaved(let error):
            alert = .failed(error, action)
        case .outcomeUnknown(let error):
            alert = .outcomeUnknown(error, action)
        }
    }
}
