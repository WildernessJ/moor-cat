import Foundation
import Observation

/// The account's field settings changes on their way to the server, one at a time and in order.
/// `AppModel` keeps the only one of the session, so a change lands even if its screen closes, and a
/// failure waits for an alert.
@MainActor
@Observable
final class FieldSettingsEditor {
    /// The changes not yet known to have landed, the one being sent or failed first.
    enum Phase: Equatable, Sendable {
        case idle
        case sending([FieldSettingsChange])
        case failed(SendFailure, unsent: [FieldSettingsChange])
    }

    private(set) var phase: Phase = .idle
    /// The running sends; tests await it.
    private(set) var sending: Task<Void, Never>?

    private let client: MeerkatClient
    private let land: @MainActor (FieldSettingValue) async -> Void

    init(client: MeerkatClient, land: @escaping @MainActor (FieldSettingValue) async -> Void) {
        self.client = client
        self.land = land
    }

    /// `settings` with the unsent changes made, so a switch moves at once.
    func shown(_ settings: FieldSettings) -> FieldSettings { unsent.reduce(settings) { $1.applied(to: $0) } }

    func change(_ change: FieldSettingsChange) { send([change]) }

    /// Also Try Again, with the failure's unsent changes: sending a change again gives the same
    /// setting whether or not the last attempt landed.
    func send(_ changes: [FieldSettingsChange]) {
        let isSending = if case .sending = phase { true } else { false }
        phase = .sending(unsent + changes)
        if !isSending { sending = Task { await run() } }
    }

    /// Closes the alert and drops the unsent changes.
    func dismiss() {
        if case .failed = phase { phase = .idle }
    }

    private var unsent: [FieldSettingsChange] {
        switch phase {
        case .idle: []
        case .sending(let unsent), .failed(_, let unsent): unsent
        }
    }

    private func run() async {
        while let next = unsent.first {
            do throws(SendFailure) {
                await land(try await client.changeFieldSettings(next))
            } catch {
                phase = .failed(error, unsent: unsent)
                return
            }
            let rest = Array(unsent.dropFirst())
            phase = rest.isEmpty ? .idle : .sending(rest)
        }
    }
}
