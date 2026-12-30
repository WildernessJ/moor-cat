import SwiftUI

/// Creates, edits or deletes one activity and chooses who took part. Like `NoteEditorSheet`, the
/// editor owns every request, and Save and Delete run in their own `Task`.
struct ActivityEditorSheet: View {
    @Bindable var editor: RecordEditor<ActivityResource>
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
            .navigationTitle(editor.isNew ? "New Activity" : "Edit Activity")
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
            .editorAlert(editor, noun: "activity", dismiss: dismiss)
            .confirmationDialog("Delete this activity?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Activity", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("activity-editor-confirm-delete")
            } message: {
                if editor.record?.participants.isEmpty == false {
                    Text("It is deleted for everyone who took part.")
                }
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
            // Vertical, so a long value wraps instead of truncating at large text sizes.
            Section {
                TextField("Title", text: $editor.draft.title, axis: .vertical)
                    .accessibilityIdentifier("activity-editor-title")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            Section {
                DatePicker("Date", selection: $editor.draft.pickedDate, displayedComponents: .date)
                if model.fieldSettings.release == .v2 { endDateRows }
                TextField("Location", text: $editor.draft.location, axis: .vertical)
                TextField("Description", text: $editor.draft.description, axis: .vertical)
                    .lineLimit(3...8)
            }
            Section("People") {
                ParticipantRows(chosen: $editor.draft.participants, id: "activity-editor-people", offersCircles: true)
            }
            EditorPhotoSection(editor: editor)
            if !editor.isNew {
                Section {
                    Button("Delete Activity", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        // With the keyboard still up, a menu closes and the form jumps back to the focused field (#176).
        .scrollDismissesKeyboard(.immediately)
        .disabled(!editor.isEditable)
    }

    @ViewBuilder private var endDateRows: some View {
        if let endDay = editor.draft.endDay {
            DatePicker("End Date", selection: Binding(get: { endDay.pickerDate }, set: { picked in
                editor.draft.endDay = CalendarDay(picked, in: .current)
            }), in: editor.draft.day.pickerDate..., displayedComponents: .date)
                .accessibilityIdentifier("activity-editor-end-date")
            Button("Remove End Date", role: .destructive) { editor.draft.endDay = nil }
                .accessibilityIdentifier("activity-editor-remove-end-date")
        } else {
            // The next day, because an end on the first day is no end.
            Button("Add End Date", systemImage: "plus") { editor.draft.endDay = editor.draft.day.adding(days: 1) }
                .accessibilityIdentifier("activity-editor-add-end-date")
        }
    }
}

/// The chosen people, each removed with a swipe, then the way to the picker.
struct ParticipantRows: View {
    @Environment(AppModel.self) private var model
    @Binding var chosen: Set<ContactID>
    let id: String
    /// Adds a menu that chooses everyone in a circle. Meerkat's web app has it only for activities.
    var offersCircles = false

    var body: some View {
        let choices = ParticipantChoices(directory: model.directory, pinned: chosen, query: "")
        ForEach(choices.pinned) { person in
            Label(person.displayName, systemImage: "person")
                .accessibilityIdentifier("\(id)-chosen")
        }
        .onDelete { chosen.subtract($0.map { choices.pinned[$0].id }) }
        ForEach(choices.unknown, id: \.self) { _ in
            Label("A contact not on this phone yet", systemImage: "person.badge.clock")
                .foregroundStyle(.secondary)
        }
        .onDelete { chosen.subtract($0.map { choices.unknown[$0] }) }
        NavigationLink("Choose People") {
            ParticipantPicker(chosen: $chosen)
        }
        .accessibilityIdentifier(id)
        if offersCircles, !model.directory.circles.isEmpty {
            Menu {
                ForEach(model.directory.circles, id: \.self) { circle in
                    Button(circle) { chosen.add(circle: circle, in: model.directory) }
                        .accessibilityIdentifier("\(id)-circle")
                }
            } label: {
                // A menu in a row opens only from its label, so the label fills the row.
                Text("Add Circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("\(id)-add-circle")
        }
    }
}

/// A searchable multi-select over the directory, pushed inside the editor's navigation stack. With
/// `single`, a tap makes that person the only choice and closes the picker.
struct ParticipantPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var chosen: Set<ContactID>
    var title = "People"
    var single = false
    /// Never offered, such as the contact a relationship belongs to.
    var excluded: Set<ContactID> = []
    /// Makes the editor for the New Contact row; without it there is no such row. The
    /// contact it saves is chosen, as a tap on its row would.
    var newContactEditor: (() -> RecordEditor<ContactResource>?)?
    @State private var newContact: RecordEditor<ContactResource>?
    /// The sheet saved a contact; the picker closes once the sheet is gone.
    @State private var created = false
    @State private var query = ""
    @State private var isSearching = false
    /// The people chosen when the picker opened. Fixed, so ticking a row doesn't move it.
    @State private var pinned: Set<ContactID>?

    var body: some View {
        let choices = ParticipantChoices(directory: model.directory, pinned: pinned ?? chosen, query: query)
        let others = choices.others.filter { !excluded.contains($0.id) }
        List {
            if let newContactEditor {
                Button("New Contact", systemImage: "plus") { newContact = newContactEditor() }
                    .accessibilityIdentifier("participant-new-contact")
            }
            if !choices.pinned.isEmpty || !choices.unknown.isEmpty {
                Section {
                    ForEach(choices.pinned) { row($0) }
                    ForEach(choices.unknown, id: \.self) { id in
                        toggle(id) {
                            Text("A contact not on this phone yet").foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            Section {
                ForEach(others) { row($0) }
            }
        }
        .overlay {
            if !query.isEmpty && choices.pinned.isEmpty && others.isEmpty {
                ContentUnavailableView.search(text: query)
                    // The New Contact row stays under it.
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $newContact, onDismiss: { if created { dismiss() } }) { editor in
            ContactEditorSheet(editor: editor, offersBirthdayReminder: false) { id, _ in
                chosen = single ? [id] : chosen.union([id])
                created = true
            }
        }
        .searchable(text: $query, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, email or phone")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { pinned = pinned ?? chosen }
    }

    private func row(_ person: Person) -> some View {
        toggle(person.id) {
            HStack(spacing: 12) {
                Avatar(person: person, size: 36)
                Text(person.displayName)
                if person.isArchived {
                    Text("Archived")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
    }

    private func toggle<Content: View>(_ id: ContactID, @ViewBuilder label: () -> Content) -> some View {
        let isChosen = chosen.contains(id)
        return Button {
            if single {
                chosen = [id]
                // A search still open when the picker closes stays on the screen under it.
                isSearching = false
                dismiss()
            } else if isChosen {
                chosen.remove(id)
            } else {
                chosen.insert(id)
            }
        } label: {
            HStack {
                label().foregroundStyle(Color.primary)
                Spacer()
                if isChosen {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("participant-choice")
    }
}

extension ActivityDraft {
    var pickedDate: Date {
        get { day.pickerDate }
        set { start(on: CalendarDay(newValue, in: .current)) }
    }
}
