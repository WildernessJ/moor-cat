import SwiftUI

/// Creates, edits or deletes one of a contact's life events. Like `JobEditorSheet`, the editor owns
/// every request, and Save and Delete run in their own `Task`.
struct LifeEventEditorSheet: View {
    @Bindable var editor: RecordEditor<LifeEventResource>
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
            .navigationTitle(editor.isNew ? "New Life Event" : "Edit Life Event")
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
                            .accessibilityIdentifier("life-event-editor-save")
                    }
                }
            }
            .editorAlert(editor, noun: "life event", dismiss: dismiss)
            .confirmationDialog("Delete this life event?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Life Event", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("life-event-editor-confirm-delete")
            } message: {
                Text("This can’t be undone.")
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
                HStack {
                    TextField("Type", text: $editor.draft.type)
                        .accessibilityIdentifier("life-event-editor-type")
                    Menu {
                        ForEach(LifeEventResource.presets, id: \.self) { preset in
                            Button(preset) { editor.draft.type = preset }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .accessibilityLabel("Choose a Type")
                    .accessibilityIdentifier("life-event-editor-presets")
                }
            } header: {
                Text("Type")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            Section {
                if editor.draft.date == nil { LabeledContent("Date", value: "Unknown") }
                PartialDateRows(title: "Date", date: $editor.draft.date, id: "life-event-date", removable: false)
            }
            Section("Note") {
                TextField("Note", text: $editor.draft.note, axis: .vertical)
                    .lineLimit(3...)
                    .accessibilityIdentifier("life-event-editor-note")
            }
            if !editor.isNew {
                Section {
                    Button("Delete Life Event", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("life-event-editor-delete")
                }
            }
        }
        .disabled(!editor.isEditable)
    }
}
