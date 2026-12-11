import Foundation
import Observation

/// What a list tells the user after a completion that didn't simply land.
enum CompletionAlert: Equatable, Sendable {
    /// Someone changed it since the row loaded; nothing was completed, and the row shows theirs.
    case changed
    /// It is gone from the server, and from the list.
    case gone
    case rejected(String)
    /// Nothing happened on the server; Try Again completes.
    case failed(MeerkatError)
    /// The completion may have landed; Try Again checks before it posts again.
    case outcomeUnknown(MeerkatError)
}

/// One completion, from the swipe to the landed change. Only `AppModel.completer(_:_:)` makes one,
/// and only where `R.canComplete` allows it on this server. There is no sheet: the list shows the alert.
@MainActor
@Observable
final class RecordCompleter<R: CompletableResource>: Identifiable {
    enum Phase: Equatable, Sendable {
        case idle, completing, finished
    }

    let key: R.Key
    private(set) var phase: Phase = .idle
    var alert: CompletionAlert?
    var isBusy: Bool { phase == .completing }

    private let seen: R.Value
    private let missing: Set<ServerFeature>
    /// Set after `.outcomeUnknown`, so Try Again looks before it posts again.
    private var mayHaveLanded = false
    private let client: MeerkatClient
    private let land: @MainActor (RecordChange<R.Value>) async -> Void

    init(seen: R.Value, missing: Set<ServerFeature>, client: MeerkatClient,
         land: @escaping @MainActor (RecordChange<R.Value>) async -> Void) {
        key = R.key(of: seen)
        self.seen = seen
        self.missing = missing
        self.client = client
        self.land = land
    }

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    func complete() async {
        guard phase == .idle else { return }
        alert = nil
        phase = .completing
        do throws(WriteFailure<R>) {
            let change = try await client.complete(R.self, seen, missing: missing, mayHaveLanded: mayHaveLanded)
            await land(change)
            phase = .finished
        } catch {
            phase = .idle
            switch error {
            case .changedOnServer(let latest):
                await land(.saved(latest.value))
                alert = .changed
            case .gone:
                await land(.deleted(seen))
                alert = .gone
            case .rejected(let message):
                alert = .rejected(message)
            case .notSaved(let error):
                alert = .failed(error)
            case .outcomeUnknown(let error):
                mayHaveLanded = true
                alert = .outcomeUnknown(error)
            }
        }
    }
}
