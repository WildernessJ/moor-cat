import Foundation
import Observation

enum EditTarget<R: EditableResource>: Hashable, Sendable {
    case new(in: R.Parent)
    case existing(R.Key)
}

enum EditorPhase: Equatable, Sendable {
    case opening, editing, saving, deleting, finished
}

enum EditorAction: Equatable, Sendable {
    case open, save, delete
}

/// One alert per outcome the user must act on. The draft stays on screen whatever it says.
enum EditorAlert: Equatable, Sendable {
    /// Someone changed the record since it opened; nothing was written. Reload or keep editing.
    case changed
    /// The record, or for a new one its contact, is gone from the server.
    case gone
    /// Meerkat refused the change, with its message.
    case rejected(String)
    /// Nothing happened on the server; Try Again repeats the action.
    case failed(MeerkatError, EditorAction)
    /// The write may have landed; Try Again checks before it writes again.
    case outcomeUnknown(MeerkatError, EditorAction)
}

/// One edit screen's state, from its fresh GET (ADR-0011 step 1) to the landed write. Only
/// `AppModel.editor(_:)` makes one: it alone holds the client and the snapshot.
@MainActor
@Observable
final class RecordEditor<R: EditableResource>: Identifiable {
    private enum Subject {
        case new(R.Parent)
        case unopened(R.Key)
        case opened(ServerCopy<R>)
    }

    var draft: R.Draft
    private(set) var phase: EditorPhase
    var alert: EditorAlert?
    /// The saved record's key once a save lands, so a new record's screen can open it.
    private(set) var savedKey: R.Key?

    private var subject: Subject
    /// The draft the user started from; Save needs a change from it.
    private var opened: R.Draft
    /// The server's copy from the last conflict, for Reload.
    private var conflicting: ServerCopy<R>?
    /// The draft a create sent when its outcome was unknown. The next Save looks for the record it
    /// may have made before it posts, even when the form changed since (#103).
    private var unsettled: R.Draft?
    private let client: MeerkatClient
    private let knownKeys: Set<R.Key>
    private let land: @MainActor (RecordChange<R.Value>) async -> Void

    init(target: EditTarget<R>, client: MeerkatClient, knownKeys: Set<R.Key>, today: Date = .now,
         land: @escaping @MainActor (RecordChange<R.Value>) async -> Void) {
        let first: R.Draft
        switch target {
        case .new(let parent):
            first = R.newDraft(in: parent, today: today)
            subject = .new(parent)
            phase = .editing
        case .existing(let key):
            // No form shows until `open()` replaces this with the server's values.
            first = R.newDraft(today: today)
            subject = .unopened(key)
            phase = .opening
        }
        draft = first
        opened = first
        self.client = client
        self.knownKeys = knownKeys
        self.land = land
    }

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    var isNew: Bool { newParent != nil }

    /// Where a new record will go; nil for an existing record.
    var newParent: R.Parent? {
        if case .new(let parent) = subject { parent } else { nil }
    }

    var isEditable: Bool { phase == .editing }
    var hasChanges: Bool { draft != opened }
    var problems: [String] { R.problems(draft) }
    var canSave: Bool { isEditable && hasChanges && problems.isEmpty }

    var canDelete: Bool {
        if isEditable, case .opened = subject { true } else { false }
    }

    /// The server's copy the form started from, which Delete removes; nil until opened and for a new record.
    var record: R.Value? {
        if case .opened(let copy) = subject { copy.value } else { nil }
    }

    func open() async {
        guard phase == .opening, case .unopened(let key) = subject else { return }
        alert = nil
        do throws(MeerkatError) {
            adopt(try await client.fetch(R.self, key))
        } catch .notFound {
            alert = .gone
        } catch {
            alert = .failed(error, .open)
        }
    }

    func save() async {
        guard canSave else { return }
        let sent = draft
        phase = .saving
        do throws(WriteFailure<R>) {
            let copy: ServerCopy<R>
            switch subject {
            case .new(let parent):
                copy = try await create(sent, in: parent)
            case .opened(let base):
                copy = try await client.update(base, to: sent)
            case .unopened:
                phase = .opening
                return
            }
            await land(.saved(copy.value))
            savedKey = copy.key
            phase = .finished
        } catch {
            phase = .editing
            await show(error, after: .save)
        }
    }

    func delete() async {
        guard isEditable, case .opened(let base) = subject else { return }
        phase = .deleting
        do throws(WriteFailure<R>) {
            try await client.delete(base)
            await land(.deleted(base.value))
            phase = .finished
        } catch {
            phase = .editing
            await show(error, after: .delete)
        }
    }

    /// After a conflict: the server's copy replaces the draft, with no request.
    func reload() {
        guard let conflicting else { return }
        self.conflicting = nil
        alert = nil
        adopt(conflicting)
    }

    func retry(_ action: EditorAction) async {
        switch action {
        case .open: await open()
        case .save: await save()
        case .delete: await delete()
        }
    }

    /// A record the earlier POST made becomes this screen's record, and the form's changes since
    /// go to it as an update; a later failure then retries the update, never another POST.
    private func create(_ sent: R.Draft, in parent: R.Parent) async throws(WriteFailure<R>) -> ServerCopy<R> {
        if let earlier = unsettled {
            if let found = try await client.findCreated(R.self, earlier, in: parent, knownKeys: knownKeys) {
                unsettled = nil
                subject = .opened(found)
                opened = R.draft(of: found.value)
                await land(.saved(found.value))
                return try await client.update(found, to: sent)
            }
            unsettled = nil
        }
        do throws(WriteFailure<R>) {
            return try await client.create(R.self, sent, in: parent, knownKeys: knownKeys)
        } catch {
            if case .outcomeUnknown = error { unsettled = sent }
            throw error
        }
    }

    private func adopt(_ copy: ServerCopy<R>) {
        subject = .opened(copy)
        opened = R.draft(of: copy.value)
        draft = opened
        phase = .editing
    }

    private func show(_ failure: WriteFailure<R>, after action: EditorAction) async {
        switch failure {
        case .changedOnServer(let latest):
            conflicting = latest
            alert = .changed
        case .gone:
            alert = .gone
            if case .opened(let base) = subject { await land(.deleted(base.value)) }
        case .rejected(let message):
            alert = .rejected(message)
        case .notSaved(let error):
            alert = .failed(error, action)
        case .outcomeUnknown(let error):
            alert = .outcomeUnknown(error, action)
        }
    }
}

extension RecordEditor where R == ContactResource {
    /// False when the copy this form opened from has no `anniversary` key: that server ignores one
    /// in a write (#150). The snapshot's field settings can be older than the server.
    var offersAnniversary: Bool {
        if case .opened(let copy) = subject { copy.hasKey("anniversary") } else { true }
    }

    /// After a save of an existing contact: from the server's copy the form opened to the birthday
    /// it saved. Nil when no reminder can follow.
    var birthdayChange: BirthdayChange? {
        record.flatMap { BirthdayChange(from: $0.birthday, to: draft.birthday) }
    }
}
