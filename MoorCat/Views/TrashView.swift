import SwiftUI

/// The deleted contacts that Meerkat 2.0 still holds. Each action runs in its own task, so it lands
/// even if the screen goes away.
struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var trash: ContactTrash?
    @State private var confirmingEmpty = false
    @State private var isRetrying = false

    var body: some View {
        List {
            if let held = trash?.trash, !held.contacts.isEmpty {
                Section {
                    ForEach(held.contacts) { contact in
                        TrashRow(contact: contact, phase: trash?.phase ?? .idle, perform: perform)
                    }
                } footer: {
                    Text(held.retentionNote)
                }
            }
            if let failure = trash?.loadFailure {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Couldn't load the trash.")
                        Text(AppModel.message(for: failure))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("trash-failed")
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
                    .accessibilityIdentifier("trash-retry")
                }
            }
        }
        .overlay {
            if trash?.loadFailure == nil {
                if let held = trash?.trash {
                    if held.contacts.isEmpty {
                        ContentUnavailableView("The Trash Is Empty", systemImage: "trash",
                                               description: Text(held.retentionNote))
                    }
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Trash")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if trash?.trash?.contacts.isEmpty == false {
                ToolbarItem(placement: .topBarTrailing) {
                    if trash?.phase == .sending(.empty) {
                        ProgressView()
                    } else {
                        emptyButton
                    }
                }
            }
        }
        .refreshable { await trash?.load() }
        .task {
            if trash == nil { trash = model.contactTrash() }
            await trash?.load()
        }
        .trashAlert(trash)
    }

    private var emptyButton: some View {
        Button("Empty") { confirmingEmpty = true }
            .disabled(trash?.isBusy == true)
            .accessibilityLabel("Empty Trash")
            .accessibilityIdentifier("trash-empty")
            // On the button: the dialog's arrow points at what it is attached to.
            .confirmationDialog(Trash.emptyConfirmation.title, isPresented: $confirmingEmpty, titleVisibility: .visible) {
                Button("Empty Trash", role: .destructive) { perform(.empty) }
                    .accessibilityIdentifier("trash-confirm-empty")
            } message: {
                Text(Trash.emptyConfirmation.message)
            }
    }

    private func perform(_ action: ContactTrash.Action) {
        Task { await trash?.perform(action) }
    }

    private func retry() {
        isRetrying = true
        Task {
            await trash?.load()
            isRetrying = false
        }
    }
}

private struct TrashRow: View {
    let contact: TrashedContact
    let phase: ContactTrash.Phase
    /// Deletes for good only after the row's confirmation.
    let perform: (ContactTrash.Action) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmingPurge = false

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(contact.displayName)
                Text("Deleted on \(day(contact.deletedAt))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let purgeAt = contact.purgeAt {
                    Text("Will be deleted for good on \(day(purgeAt))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityActions {
                if canAct {
                    Button("Restore", action: restore)
                    Button("Delete for Good") { confirmingPurge = true }
                }
            }
            .accessibilityIdentifier("trash-row")
            if isSending {
                ProgressView()
            } else {
                Button("Restore", action: restore)
                    // A bordered button takes only its own taps; a plain one takes the whole row's.
                    .buttonStyle(.bordered)
                    .disabled(!canAct)
                    .accessibilityLabel("Restore \(contact.displayName)")
                    .accessibilityIdentifier("trash-restore")
            }
        }
        // Not a full swipe, and no destructive role: with it, the row animates away before the
        // confirmation.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canAct {
                Button("Delete for Good", systemImage: "trash") { confirmingPurge = true }
                    .tint(.red)
                    .accessibilityIdentifier("trash-delete")
            }
        }
        .contextMenu {
            if canAct {
                Button("Restore", systemImage: "arrow.uturn.backward", action: restore)
                Button("Delete for Good", systemImage: "trash", role: .destructive) { confirmingPurge = true }
            }
        }
        // On the row, not the list: the dialog's arrow points at what it is attached to.
        .confirmationDialog(contact.purgeConfirmation.title, isPresented: $confirmingPurge, titleVisibility: .visible) {
            Button("Delete for Good", role: .destructive) { perform(.purge(contact.id)) }
                .accessibilityIdentifier("trash-confirm-delete")
        } message: {
            Text(contact.purgeConfirmation.message)
        }
    }

    private func restore() { perform(.restore(contact.id)) }

    /// The user's local day, unlike a note's or an activity's (`Date.formattedMeerkatDay`).
    private func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide).year()) }

    private var canAct: Bool { if case .sending = phase { false } else { true } }

    private var isSending: Bool {
        phase == .sending(.restore(contact.id)) || phase == .sending(.purge(contact.id))
    }
}
