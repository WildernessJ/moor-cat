import Foundation
import Observation

/// Archive or Unarchive on one contact page. Only `AppModel.contactArchiver(for:)` makes one. The
/// page keeps it for its progress and alert; the write runs in its own task, so it lands even if the
/// page goes away.
@MainActor
@Observable
final class ContactArchiver {
    enum Phase: Equatable, Sendable {
        case idle
        /// `archived` is the value being sent.
        case sending(archived: Bool)
        case failed(SendFailure, archived: Bool)
    }

    let contact: ContactID
    private(set) var phase: Phase = .idle
    var isBusy: Bool { if case .sending = phase { true } else { false } }

    private let client: MeerkatClient
    private let land: @MainActor (_ patch: @escaping (Snapshot) -> Snapshot?) async -> Void

    init(contact: ContactID, client: MeerkatClient,
         land: @escaping @MainActor (_ patch: @escaping (Snapshot) -> Snapshot?) async -> Void) {
        self.contact = contact
        self.client = client
        self.land = land
    }

    /// Also Try Again: sending the value again leaves the contact with it whether or not the last
    /// attempt landed.
    func set(_ archived: Bool) async {
        guard !isBusy else { return }
        phase = .sending(archived: archived)
        let id = contact
        do throws(SendFailure) {
            try await client.setArchived(archived, of: id)
            await land { snapshot in
                snapshot.directory.settingArchived(id, archived).map { snapshot.replacing(directory: $0) }
            }
            phase = .idle
        } catch {
            // The page closes, as after a delete.
            if error == .gone { await land { $0.removingPerson(id) } }
            phase = .failed(error, archived: archived)
        }
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }
}
