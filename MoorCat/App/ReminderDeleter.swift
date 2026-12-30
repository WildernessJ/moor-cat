import Foundation
import Observation

/// The reminders that the contact page offers to delete after an edit marked the contact as deceased.
struct ReminderDeletionOffer: Equatable, Sendable {
    let ids: Set<UInt>

    var title: String {
        ids.count == 1 ? "Delete this contact's reminder?" : "Delete this contact's \(ids.count) reminders?"
    }
}

/// Deletes the offered reminders of one contact. Only `AppModel.reminderDeleter(for:)` makes one. The
/// page keeps it for its alert; the deletes run in their own task, so they land even if the page goes
/// away.
@MainActor
@Observable
final class ReminderDeleter {
    enum Phase: Equatable, Sendable {
        case idle
        case deleting
        case failed(SendFailure, left: Set<UInt>)
    }

    let contact: ContactID
    private(set) var phase: Phase = .idle
    var isBusy: Bool { phase == .deleting }

    private let client: MeerkatClient
    private let land: @MainActor (_ patch: @escaping (Snapshot) -> Snapshot?) async -> Void

    init(contact: ContactID, client: MeerkatClient,
         land: @escaping @MainActor (_ patch: @escaping (Snapshot) -> Snapshot?) async -> Void) {
        self.contact = contact
        self.client = client
        self.land = land
    }

    /// Also Try Again, with the ids that are left. It reads the contact's reminders first (ADR-0004),
    /// so an id that is gone, or that is now on another contact, gets no request.
    func delete(_ ids: Set<UInt>) async {
        guard !isBusy else { return }
        phase = .deleting
        let contact = contact
        var left = ids
        do throws(SendFailure) {
            let held = try await heldIDs()
            for id in ids.sorted() {
                if held.contains(id) { try await client.deleteReminder(id) }
                await land { snapshot in
                    snapshot.directory.updatingDetails(of: contact) { $0.reminders = $0.reminders.removing(id) }
                        .map { snapshot.replacing(directory: $0) }
                }
                left.remove(id)
            }
            phase = .idle
        } catch {
            // The page closes, as after a delete.
            if error == .gone { await land { $0.removingPerson(contact) } }
            phase = .failed(error, left: left)
        }
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }

    private func heldIDs() async throws(SendFailure) -> Set<UInt> {
        do throws(MeerkatError) {
            return Set(try await client.reminders(of: contact).map(\.key))
        } catch .notFound {
            throw .gone
        } catch {
            throw .notSaved(error)
        }
    }
}
