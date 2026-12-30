import SwiftUI

/// Creates, edits or deletes one gift and chooses whose it is. Like `ActivityEditorSheet`, the
/// editor owns every request, and Save and Delete run in their own `Task`.
struct GiftEditorSheet: View {
    @Bindable var editor: RecordEditor<GiftResource>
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
            .navigationTitle(editor.isNew ? "New Gift" : "Edit Gift")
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
                            .accessibilityIdentifier("gift-editor-save")
                    }
                }
            }
            .editorAlert(editor, noun: "gift", dismiss: dismiss)
            .confirmationDialog("Delete this gift?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Gift", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("gift-editor-confirm-delete")
            } message: {
                Text(deleteMessage)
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
                Picker("Status", selection: $editor.draft.status) {
                    ForEach(statuses, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("gift-editor-status")
                if !editor.isNew && editor.draft.status == .idea {
                    Button("Mark as Given", systemImage: "gift") {
                        editor.draft.markGiven(today: CalendarDay(.now, in: .current))
                    }
                    .accessibilityIdentifier("gift-editor-mark-given")
                }
            }
            // Vertical, so a long value wraps instead of truncating at large text sizes. Not the link: a
            // vertical field hyphenates it there, whatever its typesetting language (#84).
            Section {
                TextField("Title", text: $editor.draft.title, axis: .vertical)
                    .accessibilityIdentifier("gift-editor-title")
                TextField("Notes", text: $editor.draft.description, axis: .vertical)
                    .lineLimit(3...8)
                    .accessibilityIdentifier("gift-editor-notes")
                TextField("Link", text: $editor.draft.url)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("gift-editor-link")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            Section {
                PeriodDateRows(title: editor.draft.status == .idea ? "Planned Date" : "Date", date: $editor.draft.date,
                               id: "gift-date")
            }
            Section("People") {
                ParticipantRows(chosen: $editor.draft.contacts, id: "gift-editor-people")
            }
            if !editor.isNew {
                Section {
                    Button("Delete Gift", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("gift-editor-delete")
                }
            }
        }
        // With the keyboard still up, a menu closes and the form jumps back to the focused field (#176).
        .scrollDismissesKeyboard(.immediately)
        .disabled(!editor.isEditable)
    }

    /// With the gift's own status when it is one that only a later Meerkat has.
    private var statuses: [GiftStatus] {
        let known: [GiftStatus] = [.idea, .given, .received]
        guard let own = editor.record?.status, !known.contains(own) else { return known }
        return known + [own]
    }

    private var deleteMessage: String {
        let final = "This can’t be undone."
        guard let gift = editor.record, gift.contacts.count > 1 else { return final }
        return "It is deleted for everyone it is \(gift.status == .received ? "from" : "for"). \(final)"
    }
}
