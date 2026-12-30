import SwiftUI

/// Creates, edits, ends or deletes one of a contact's jobs. Ending is Current Job turned off, an
/// ordinary save. Like `RelationshipEditorSheet`, the editor owns every request, and Save and
/// Delete run in their own `Task`.
struct JobEditorSheet: View {
    @Bindable var editor: RecordEditor<JobResource>
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            Group {
                if editor.phase == .opening {
                    ProgressView()
                } else {
                    form
                }
            }
            .navigationTitle(editor.isNew ? "New Job" : "Edit Job")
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
                            .accessibilityIdentifier("job-editor-save")
                    }
                }
            }
            .editorAlert(editor, noun: "job", dismiss: dismiss)
            .confirmationDialog("Delete this job?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Job", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("job-editor-confirm-delete")
            } message: {
                Text("It leaves the contact’s employment history.")
            }
        }
        .interactiveDismissDisabled(editor.hasChanges || editor.phase == .saving || editor.phase == .deleting)
        .task { await editor.open() }
        .onChange(of: editor.phase) { _, phase in
            if phase == .finished { dismiss() }
        }
    }

    private var form: some View {
        let today = CalendarDay(.now, in: .current)
        return Form {
            Section {
                TextField("Organization", text: $editor.draft.organization)
                    .textContentType(.organizationName)
                    .accessibilityIdentifier("job-editor-organization")
                TextField("Job Title", text: $editor.draft.jobTitle)
                    .textContentType(.jobTitle)
                    .accessibilityIdentifier("job-editor-title")
                TextField("Department", text: $editor.draft.department)
                    .accessibilityIdentifier("job-editor-department")
                TextField("Role", text: $editor.draft.role)
                    .accessibilityIdentifier("job-editor-role")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            Section("Start") {
                PeriodDateRows(title: "Start Date", date: $editor.draft.start, id: "job-start")
            }
            Section("End") {
                Toggle("Current Job", isOn: Binding(get: { editor.draft.isCurrent }, set: {
                    editor.draft.setCurrent($0, today: today)
                }))
                .accessibilityIdentifier("job-editor-current")
                if case .ended(let end) = editor.draft.end {
                    PeriodDateRows(title: "End Date", date: Binding(get: { end }, set: { editor.draft.end = .ended($0) }),
                                id: "job-end", removable: false, latest: today)
                }
            }
            Section("Notes") {
                TextField("Notes", text: $editor.draft.notes, axis: .vertical)
                    .lineLimit(3...)
                    .accessibilityIdentifier("job-editor-notes")
            }
            if !editor.isNew {
                Section {
                    Button("Delete Job", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("job-editor-delete")
                }
            }
        }
        // With the keyboard still up, a menu closes and the form jumps back to the focused field (#176).
        .scrollDismissesKeyboard(.immediately)
        .disabled(!editor.isEditable)
    }
}
