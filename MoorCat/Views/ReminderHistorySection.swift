import SwiftUI

/// The newest completed reminders, then Show All. No section while the first load runs and none
/// when there is nothing to show. A failed load says so: a missing section would read as "none".
struct ReminderHistorySection: View {
    let history: ReminderHistory
    /// Empty in the timeline layout, where the timeline holds them.
    let completions: [ReminderCompletion]
    @Binding var showsAll: Bool
    let delete: (ReminderCompletion) -> Void
    @State private var isRetrying = false

    var body: some View {
        let failure: MeerkatError? = if case .failed(let error) = history.loadState { error } else { nil }
        let listed = listedCompletions(completions, showsAll: showsAll)
        if !completions.isEmpty || failure != nil {
            Section("Completed Reminders") {
                ForEach(listed) { completion in
                    ReminderCompletionRow(completion: completion, inTimeline: false, deletion: history.deletion) {
                        delete(completion)
                    }
                }
                if listed.count < completions.count {
                    Button("Show All (\(completions.count))") { showsAll = true }
                        .accessibilityIdentifier("reminder-completions-show-all")
                }
                if let failure {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Couldn't load the completed reminders.")
                        Text(AppModel.message(for: failure))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("reminder-completions-failed")
                    Button(action: retry) {
                        HStack {
                            Label("Try Again", systemImage: "arrow.clockwise")
                            if isRetrying {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isRetrying)
                    .accessibilityIdentifier("reminder-completions-retry")
                }
            }
        }
    }

    private func retry() {
        isRetrying = true
        Task {
            await history.load()
            isRetrying = false
        }
    }
}

struct ReminderCompletionRow: View {
    let completion: ReminderCompletion
    /// The timeline has no "Completed Reminders" header, so the row carries a title there.
    let inTimeline: Bool
    let deletion: ReminderHistory.Deletion
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if inTimeline {
                Text("Reminder Completed")
                    .font(.headline)
                Text(day)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(completion.message)
                    .padding(.top, 2)
            } else {
                Text(completion.message)
                Text("Completed \(day)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        // Not a full swipe, and no destructive role: with it, the row animates away before the
        // confirmation.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canDelete {
                Button("Delete", systemImage: "trash", action: delete)
                    .tint(.red)
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = completion.message }
            if canDelete { Button("Delete", systemImage: "trash", role: .destructive, action: delete) }
        }
        .accessibilityActions {
            if canDelete { Button("Delete", action: delete) }
        }
        .overlay(alignment: .trailing) {
            if deletion == .sending(completion.id) { ProgressView() }
        }
        .accessibilityIdentifier("reminder-completion-row")
    }

    /// The user's local day, unlike a note's or an activity's (`Date.formattedMeerkatDay`).
    private var day: String { completion.completedAt.formatted(.dateTime.day().month(.wide).year()) }

    private var canDelete: Bool { if case .sending = deletion { false } else { true } }
}
