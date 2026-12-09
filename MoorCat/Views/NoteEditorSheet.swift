import SwiftUI

/// Creates, edits or deletes one note. The editor owns every request; this view only shows its
/// state. Save and Delete run in their own `Task`, so a write the user dismisses mid-flight still
/// lands in the snapshot.
struct NoteEditorSheet: View {
    @Bindable var editor: RecordEditor<NoteResource>
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    /// About eight lines at any text size; the form scrolls past it to the date.
    @ScaledMetric(relativeTo: .body) private var textHeight: CGFloat = 180

    var body: some View {
        NavigationStack {
            Group {
                if editor.phase == .opening {
                    ProgressView()
                } else {
                    form
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if editor.phase == .saving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await editor.save() } }
                            .disabled(!editor.canSave)
                    }
                }
            }
            .alert(editor.alert?.title(noun: "note") ?? "", isPresented: alertShown, presenting: editor.alert) { alert in
                buttons(for: alert)
            } message: { alert in
                Text(alert.message(noun: "note", isNew: editor.isNew))
            }
            .confirmationDialog("Delete this note?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive) { Task { await editor.delete() } }
            }
        }
        .interactiveDismissDisabled(editor.hasChanges || editor.phase == .saving || editor.phase == .deleting)
        .task { await editor.open() }
        .onChange(of: editor.phase) { _, phase in
            if phase == .finished { dismiss() }
        }
    }

    private var form: some View {
        Form {
            Section {
                TextEditor(text: $editor.draft.content)
                    .frame(minHeight: textHeight)
                    .accessibilityLabel("Note")
                    .accessibilityIdentifier("note-editor-text")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first {
                    Text(problem)
                } else if isNewJournalNote {
                    Text("Journal notes belong to no contact. To add a note to a contact, use Add Note on the contact's page.")
                }
            }
            Section {
                DatePicker("Date", selection: $editor.draft.pickedDate, displayedComponents: .date)
            }
            if !editor.isNew {
                Section {
                    Button("Delete Note", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .disabled(!editor.isEditable)
    }

    private var isNewJournalNote: Bool { editor.newParent == .journal }

    private var title: String {
        if isNewJournalNote { "New Journal Note" } else if editor.isNew { "New Note" } else { "Edit Note" }
    }

    private var alertShown: Binding<Bool> {
        Binding(get: { editor.alert != nil }, set: { if !$0 { editor.alert = nil } })
    }

    @ViewBuilder private func buttons(for alert: EditorAlert) -> some View {
        switch alert {
        case .changed:
            Button("Reload") { editor.reload() }
            Button("Keep Editing", role: .cancel) {}
        case .gone:
            Button("Close") { dismiss() }
        case .rejected:
            Button("OK", role: .cancel) {}
        case .failed(_, .open):
            Button("Try Again") { Task { await editor.retry(.open) } }
            Button("Close", role: .cancel) { dismiss() }
        case .failed(_, let action), .outcomeUnknown(_, let action):
            Button("Try Again") { Task { await editor.retry(action) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

@MainActor extension EditorAlert {
    func title(noun: String) -> String {
        switch self {
        case .changed: "Changed on the Server"
        case .gone: "Not Found"
        case .rejected: "Not Saved"
        case .failed(_, .open): "Can't Open the \(noun.capitalized)"
        case .failed(_, .save): "Not Saved"
        case .failed(_, .delete): "Not Deleted"
        case .outcomeUnknown(_, .delete): "Maybe Not Deleted"
        case .outcomeUnknown: "Maybe Not Saved"
        }
    }

    func message(noun: String, isNew: Bool) -> String {
        switch self {
        case .changed:
            "This \(noun) changed on the server. Reload shows the server's version and discards your changes."
        case .gone:
            isNew ? "Its contact is no longer on the server." : "This \(noun) was deleted on the server."
        case .rejected(let reason):
            "The server refused the \(noun): \(reason)"
        case .failed(let error, _):
            AppModel.message(for: error)
        case .outcomeUnknown(let error, let action):
            "Moor Cat can't tell whether the server \(action == .delete ? "deleted" : "saved") the \(noun). "
                + "Try Again checks first. \(AppModel.message(for: error))"
        }
    }
}

extension NoteDraft {
    /// Local midnight of the day, so the picker, which works in this phone's zone, shows the same day.
    var pickedDate: Date {
        get {
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = .current
            return gregorian.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? .now
        }
        set { day = CalendarDay(newValue, in: .current) }
    }
}
