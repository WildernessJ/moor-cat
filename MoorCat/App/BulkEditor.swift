import Foundation
import Observation

/// Sends the bulk edit form's change. Only `AppModel.bulkEditor()` makes one. The form keeps it for its
/// progress, its alert and the result; the write runs in its own task, so it lands even if the form goes
/// away.
@MainActor
@Observable
final class BulkEditor: Identifiable {
    enum Phase: Equatable, Sendable {
        case idle
        case sending
        case failed(SendFailure, BulkEdit)
        case finished(BulkEditResult)
    }

    private(set) var phase: Phase = .idle
    var isBusy: Bool { phase == .sending }

    private let client: MeerkatClient
    private let refresh: @MainActor () async -> Void
    /// The last edit whose reply was lost.
    private var unanswered: BulkEdit?

    /// `refresh` reads the server again, from after the call.
    init(client: MeerkatClient, refresh: @escaping @MainActor () async -> Void) {
        self.client = client
        self.refresh = refresh
    }

    /// Also Try Again: `MeerkatClient.bulkUpdate` says why the same edit can go again.
    func apply(_ edit: BulkEdit) async {
        guard !isBusy else { return }
        phase = .sending
        do throws(SendFailure) {
            var result = try await client.bulkUpdate(edit)
            result.followsLostReply = unanswered == edit
            unanswered = nil
            phase = .finished(result)
            Task { await refresh() }
        } catch {
            switch error {
            case .gone:
                // The alert waits, so that the selection is without the contact when the form comes back.
                await refresh()
            case .outcomeUnknown:
                unanswered = edit
                Task { await refresh() }
            case .rejected, .notSaved:
                break
            }
            phase = .failed(error, edit)
        }
    }

    /// Closes the alert.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }
}
