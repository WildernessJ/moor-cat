import SwiftUI

/// Creates, edits or deletes one reminder. Like `NoteEditorSheet`, the editor owns every request,
/// and Save and Delete run in their own `Task`. Complete is not here: it acts on the server's
/// record, not on this draft, so it lives on the rows.
struct ReminderEditorSheet: View {
    @Bindable var editor: RecordEditor<ReminderResource>
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            Group {
                if editor.phase == .opening {
                    ProgressView()
                } else {
                    form
                }
            }
            .navigationTitle(editor.isNew ? "New Reminder" : "Edit Reminder")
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
            .editorAlert(editor, noun: "reminder", dismiss: dismiss)
            .confirmationDialog("Delete this reminder?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Reminder", role: .destructive) { Task { await editor.delete() } }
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
                TextField("Message", text: $editor.draft.message, axis: .vertical)
                    .lineLimit(2...8)
                    .accessibilityIdentifier("reminder-editor-message")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            Section {
                DatePicker("Date", selection: pickedDate, displayedComponents: .date)
                if !dynamicTypeSize.isAccessibilitySize {
                    repeatPicker.pickerStyle(.menu)
                }
            }
            // A menu picker's value shares the label's row and truncates at accessibility sizes.
            if dynamicTypeSize.isAccessibilitySize {
                Section("Repeat") {
                    repeatPicker.pickerStyle(.inline).labelsHidden()
                }
            }
            Section {
                Toggle("Email Me", isOn: $editor.draft.byMail)
                if editor.draft.recurrence != .once {
                    Toggle("Next Date Counts From Completion", isOn: $editor.draft.countsFromCompletion)
                }
            } footer: {
                if editor.draft.recurrence != .once {
                    Text("When completed, the next reminder counts from the completion date.")
                }
            }
            if !editor.isNew {
                Section {
                    Button("Delete Reminder", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .disabled(!editor.isEditable)
    }

    private var repeatPicker: some View {
        Picker("Repeat", selection: $editor.draft.recurrence) {
            ForEach(recurrences, id: \.self) { Text($0.label).tag($0) }
        }
    }

    /// A value from a newer Meerkat shows only while the reminder still has it.
    private var recurrences: [Recurrence] {
        let known: [Recurrence] = [.once, .weekly, .monthly, .quarterly, .sixMonths, .yearly]
        return known.contains(editor.draft.recurrence) ? known : known + [editor.draft.recurrence]
    }

    private var pickedDate: Binding<Date> {
        Binding(get: { editor.draft.day.pickerDate }, set: { editor.draft.day = CalendarDay($0, in: .current) })
    }
}
