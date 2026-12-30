import SwiftUI

/// Creates, edits or deletes one of a contact's relationships: who the other person is, either a
/// contact or just a name, and what they are to the contact. Like `ActivityEditorSheet`, the
/// editor owns every request, and Save and Delete run in their own `Task`.
struct RelationshipEditorSheet: View {
    @Bindable var editor: RecordEditor<RelationshipResource>
    /// The contact whose page opened the sheet, who owns the row.
    let owner: ContactID
    @Environment(AppModel.self) private var model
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
            .navigationTitle(editor.isNew ? "New Relationship" : "Edit Relationship")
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
                            .accessibilityIdentifier("relationship-editor-save")
                    }
                }
            }
            .editorAlert(editor, noun: "relationship", dismiss: dismiss)
            .confirmationDialog("Delete this relationship?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Relationship", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("relationship-editor-confirm-delete")
            } message: {
                Text("The person stays in your contacts.")
            }
        }
        .interactiveDismissDisabled(editor.hasChanges || editor.phase == .saving || editor.phase == .deleting)
        .task { await editor.open() }
        .onChange(of: editor.phase) { _, phase in
            if phase == .finished { dismiss() }
        }
    }

    private var form: some View {
        let settings = model.fieldSettings
        let unlinked = editor.draft.linked == nil
        return Form {
            Section {
                HStack {
                    TextField("Relationship", text: $editor.draft.label)
                        .accessibilityIdentifier("relationship-editor-label")
                    Menu {
                        ForEach(RelationshipResource.presets, id: \.self) { preset in
                            Button(preset) { editor.draft.label = preset }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .accessibilityLabel("Choose a Relationship")
                    .accessibilityIdentifier("relationship-editor-presets")
                }
            } header: {
                Text("Relationship")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            Section("Person") {
                if let linked = editor.draft.linked {
                    linkedPerson(linked)
                    NavigationLink("Change Contact") { picker }
                        .accessibilityIdentifier("relationship-editor-change-contact")
                    Button("Unlink Contact") { editor.draft.linked = nil }
                        .accessibilityIdentifier("relationship-editor-unlink")
                } else {
                    TextField("Name", text: $editor.draft.name)
                        .textContentType(.name)
                        .accessibilityIdentifier("relationship-editor-name")
                    NavigationLink("Link to a Contact") { picker }
                        .accessibilityIdentifier("relationship-editor-link")
                }
                if unlinked && settings.enabled.contains(.gender) { GenderPicker(gender: $editor.draft.gender) }
            }
            if unlinked && settings.enabled.contains(.birthday) {
                Section("Birthday") {
                    PartialDateRows(title: "Birthday", date: $editor.draft.birthday, id: "relationship-birthday")
                }
            }
            if settings.release == .v2 {
                Section("Start") {
                    PeriodDateRows(title: "Start Date", date: $editor.draft.period.start, id: "relationship-start")
                }
                Section("End") {
                    if editor.draft.period.end == .ended(nil) {
                        LabeledContent("End Date", value: "Unknown")
                        Button("Remove End Date", role: .destructive) { editor.draft.period.end = .current }
                    }
                    PeriodDateRows(title: "End Date", date: endDate, id: "relationship-end",
                                   latest: CalendarDay(.now, in: .current))
                }
            }
            if !editor.isNew {
                Section {
                    Button("Delete Relationship", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("relationship-editor-delete")
                }
            }
        }
        // With the keyboard still up, a menu closes and the form jumps back to the focused field (#176).
        .scrollDismissesKeyboard(.immediately)
        .disabled(!editor.isEditable)
    }

    /// Nil when there is no end, or an end that is no date.
    private var endDate: Binding<PeriodDate?> {
        Binding(get: { if case .ended(let date) = editor.draft.period.end { date } else { nil } },
                set: { date in editor.draft.period.end = date.map { .ended($0) } ?? .current })
    }

    @ViewBuilder private func linkedPerson(_ id: ContactID) -> some View {
        if let person = model.directory.person(id) {
            HStack(spacing: 12) {
                Avatar(person: person, size: 36)
                Text(person.displayName)
            }
            .accessibilityElement(children: .combine)
        } else {
            Label("A contact not on this phone yet", systemImage: "person.badge.clock")
                .foregroundStyle(.secondary)
        }
    }

    private var picker: some View {
        ParticipantPicker(chosen: linkedChoice, title: "Contact", single: true, excluded: [owner],
                          newContactEditor: newContactEditor)
    }

    /// The contact is saved and linked before this sheet saves the relationship. A relationship
    /// that fails then retries alone, so Try Again never makes a second contact.
    private func newContactEditor() -> RecordEditor<ContactResource>? {
        let contact = model.editor(EditTarget<ContactResource>.new(in: NoParent()))
        contact?.draft = editor.draft.newContact
        return contact
    }

    /// The picker's one choice. Choosing a contact the directory lacks changes nothing.
    private var linkedChoice: Binding<Set<ContactID>> {
        Binding(get: { Set(editor.draft.linked.map { [$0] } ?? []) }, set: { chosen in
            if let id = chosen.first, let person = model.directory.person(id) { editor.draft.link(to: person) }
        })
    }
}
