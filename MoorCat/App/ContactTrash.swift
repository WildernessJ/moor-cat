import Foundation
import Observation

/// The trash of a Meerkat 2.0 account, loaded when its screen appears and kept only in memory, as
/// completed reminders are (ADR-0020). Only `AppModel.contactTrash()` makes one.
@MainActor
@Observable
final class ContactTrash {
    enum Action: Hashable, Sendable {
        case restore(ContactID)
        /// Deletes one contact for good.
        case purge(ContactID)
        /// Deletes every contact in the trash for good.
        case empty
    }

    enum Phase: Equatable, Sendable {
        case idle
        case sending(Action)
        case failed(SendFailure, Action)
    }

    /// Nil until a load succeeds. A failed reload keeps it.
    private(set) var trash: Trash?
    /// Why the last load failed; nil after one that succeeded.
    private(set) var loadFailure: MeerkatError?
    private(set) var phase: Phase = .idle
    var isBusy: Bool { if case .sending = phase { true } else { false } }

    private let client: MeerkatClient
    private let restored: @MainActor () -> Void
    private var newestLoad = 0
    /// How many times an action took rows away. Not the ids: a restored contact can be deleted again,
    /// and must then show.
    private var removals = 0

    /// `restored` runs after each restore that landed.
    init(client: MeerkatClient, restored: @escaping @MainActor () -> Void) {
        self.client = client
        self.restored = restored
    }

    /// Only the newest load's reply counts, and a cancelled load changes nothing. A load that an
    /// action overtook can still list the removed row, so it reads the list again.
    func load() async {
        newestLoad += 1
        let number = newestLoad
        let removalsBefore = removals
        let result: Result<Trash, MeerkatError>
        do throws(MeerkatError) {
            result = .success(try await client.trash())
        } catch {
            result = .failure(error)
        }
        guard number == newestLoad, !Task.isCancelled else { return }
        guard removals == removalsBefore else { return await load() }
        switch result {
        case .success(let fresh):
            trash = fresh
            loadFailure = nil
        case .failure(let error):
            loadFailure = error
        }
    }

    /// Also Try Again: each action is a plain resend.
    func perform(_ action: Action) async {
        guard !isBusy else { return }
        phase = .sending(action)
        do throws(SendFailure) {
            switch action {
            case .restore(let id):
                try await client.restoreContact(id)
                remove { $0.id == id }
                restored()
            case .purge(let id):
                try await client.purgeContact(id)
                remove { $0.id == id }
            case .empty:
                try await client.emptyTrash()
                remove { _ in true }
            }
            phase = .idle
        } catch {
            phase = .failed(error, action)
            switch action {
            case .restore(let id) where error == .gone:
                remove { $0.id == id }
                await load()
            case .empty:
                // Meerkat can have deleted some contacts before the error.
                await load()
            case .restore, .purge:
                break
            }
        }
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }

    private func remove(where isRemoved: (TrashedContact) -> Bool) {
        removals += 1
        trash?.contacts.removeAll(where: isRemoved)
    }
}
