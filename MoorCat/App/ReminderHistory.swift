import Foundation
import Observation

/// One contact page's completed reminders, loaded when the page appears and kept only in memory
/// (ADR-0020). Only `AppModel.reminderHistory(for:)` makes one.
@MainActor
@Observable
final class ReminderHistory {
    /// What the last load that counted ended in. A reload changes it only when its reply is in.
    enum LoadState: Equatable, Sendable {
        /// The first load has not ended.
        case loading
        case loaded
        /// `completions` still holds what an earlier load brought.
        case failed(MeerkatError)
    }

    enum Deletion: Equatable, Sendable {
        case idle
        case sending(UInt)
        case failed(SendFailure, UInt)
    }

    let contact: ContactID
    /// Newest first.
    private(set) var completions: [ReminderCompletion] = []
    private(set) var loadState: LoadState = .loading
    private(set) var deletion: Deletion = .idle
    var isDeleting: Bool { if case .sending = deletion { true } else { false } }

    private let client: MeerkatClient
    private var newestLoad = 0
    /// A load in flight during a delete can still list the deleted record. Meerkat never gives an
    /// id out twice: its delete only marks the row.
    private var deleted: Set<UInt> = []

    init(contact: ContactID, client: MeerkatClient) {
        self.contact = contact
        self.client = client
    }

    /// Only the newest load's reply counts, and a cancelled load changes nothing.
    func load() async {
        newestLoad += 1
        let number = newestLoad
        let result: Result<[ReminderCompletion], MeerkatError>
        do throws(MeerkatError) {
            result = .success(try await client.reminderCompletions(of: contact))
        } catch {
            result = .failure(error)
        }
        guard number == newestLoad, !Task.isCancelled else { return }
        switch result {
        case .success(let fresh):
            completions = fresh.filter { !deleted.contains($0.id) }
            loadState = .loaded
        case .failure(let error):
            loadState = .failed(error)
        }
    }

    /// Also Try Again: a repeat of a delete that landed is a 404, which the client takes as done.
    func delete(_ id: UInt) async {
        guard !isDeleting else { return }
        deletion = .sending(id)
        do throws(SendFailure) {
            try await client.deleteReminderCompletion(id)
            deleted.insert(id)
            completions.removeAll { $0.id == id }
            deletion = .idle
        } catch {
            deletion = .failed(error, id)
        }
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = deletion { deletion = .idle }
    }
}
