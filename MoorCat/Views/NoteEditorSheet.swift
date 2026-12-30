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
            .editorAlert(editor, noun: "note", dismiss: dismiss)
            .confirmationDialog("Delete this note?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("note-editor-confirm-delete")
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
            EditorPhotoSection(editor: editor)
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
}

extension NoteDraft {
    var pickedDate: Date {
        get { day.pickerDate }
        set { day = CalendarDay(newValue, in: .current) }
    }
}

extension CalendarDay {
    /// Local midnight of the day, so a picker, which works in this phone's zone, shows the same day.
    var pickerDate: Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        return gregorian.date(from: DateComponents(year: year, month: month, day: day)) ?? .now
    }
}
