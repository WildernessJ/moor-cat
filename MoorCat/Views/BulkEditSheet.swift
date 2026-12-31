import SwiftUI

/// One change to all the selected contacts, on Meerkat 2.0 (#195). The editor sends it; the sheet stays
/// open, with what the user entered, until the server took it.
struct BulkEditSheet: View {
    let editor: BulkEditor
    /// The selected contacts that the app still holds. A refresh can take some away while this is open.
    let contacts: Set<ContactID>
    /// Runs before the sheet closes.
    let onApplied: (BulkEditResult) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = BulkEditDraft()
    /// Waits for the user's yes.
    @State private var pending: BulkEdit?

    var body: some View {
        let selected = model.directory.people.filter { contacts.contains($0.id) }
        let choices = draft.circleChoices(known: model.directory.circles, selected: selected)
        let checked = check(choices)
        let problem: BulkEditDraft.Problem? = if case .failure(let problem) = checked { problem } else { nil }
        NavigationStack {
            Form {
                Section {
                    NavigationLink("\(selected.count.formatted()) Selected") { SelectedContactsView(people: selected) }
                        .accessibilityIdentifier("bulk-edit-selected")
                } footer: {
                    if problem == .noContacts || problem == .tooManyContacts { ProblemText(problem) }
                }
                CircleSection(draft: $draft, choices: choices, problem: problem)
                let fields = BulkTextField.shown(by: model.fieldSettings.enabled)
                if !fields.isEmpty { TextSection(draft: $draft, fields: fields, problem: problem) }
                Section {
                    Picker("Archive", selection: $draft.archived) {
                        Text("No Change").tag(Bool?.none)
                        Text("Archive").tag(Bool?.some(true))
                        Text("Unarchive").tag(Bool?.some(false))
                    }
                    .accessibilityIdentifier("bulk-edit-archive")
                } footer: {
                    if draft.archived == true { Text("Meerkat deletes the reminders of a contact that it archives.") }
                }
            }
            // With the keyboard still up, a menu closes and the form jumps back to the focused field (#176).
            .scrollDismissesKeyboard(.immediately)
            .disabled(editor.isBusy)
            .navigationTitle("Edit \(selected.count.formatted()) \(selected.count == 1 ? "Contact" : "Contacts")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // The user has to see how the change ended.
                    Button("Cancel") { dismiss() }
                        .disabled(editor.isBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if editor.isBusy {
                        ProgressView()
                    } else {
                        applyButton(checked)
                    }
                }
            }
            .bulkEditAlert(editor)
        }
        .interactiveDismissDisabled(draft != BulkEditDraft() || editor.isBusy)
        .onChange(of: editor.phase) { _, phase in
            guard case .finished(let result) = phase else { return }
            onApplied(result)
            dismiss()
        }
    }

    private func check(_ choices: [BulkEditDraft.CircleChoice]) -> Result<BulkEdit, BulkEditDraft.Problem> {
        do throws(BulkEditDraft.Problem) {
            return .success(try draft.edit(of: contacts, known: choices.map(\.name), enabled: model.fieldSettings.enabled))
        } catch {
            return .failure(error)
        }
    }

    private func applyButton(_ checked: Result<BulkEdit, BulkEditDraft.Problem>) -> some View {
        let edit = try? checked.get()
        return Button("Apply") {
            guard let edit else { return }
            if edit.confirmation == nil { apply(edit) } else { pending = edit }
        }
        .disabled(edit == nil)
        .accessibilityIdentifier("bulk-edit-apply")
        // On the button: the dialog's arrow points at what it is attached to.
        .confirmationDialog(pending?.confirmation?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { edit in
            Button("Apply", role: .destructive) { apply(edit) }
                .accessibilityIdentifier("bulk-edit-confirm")
        } message: { edit in
            Text(edit.confirmation?.message ?? "")
        }
    }

    private func apply(_ edit: BulkEdit) {
        Task { await editor.apply(edit) }
    }
}

private struct SelectedContactsView: View {
    let people: [Person]

    var body: some View {
        List(people) { PersonRow(person: $0) }
            .navigationTitle("\(people.count.formatted()) Selected")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProblemText: View {
    let problem: BulkEditDraft.Problem?

    init(_ problem: BulkEditDraft.Problem?) { self.problem = problem }

    var body: some View {
        if let message = problem?.message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityIdentifier("bulk-edit-problem")
        }
    }
}

/// One choice for each circle, so none can be both added and removed.
private struct CircleSection: View {
    @Binding var draft: BulkEditDraft
    let choices: [BulkEditDraft.CircleChoice]
    let problem: BulkEditDraft.Problem?

    var body: some View {
        Section {
            ForEach(choices, id: \.name) { circle in
                Picker(circle.name, selection: $draft[circle: circle.name]) {
                    Text("No Change").tag(BulkEditDraft.CircleChange?.none)
                    Text("Add").tag(BulkEditDraft.CircleChange?.some(.add))
                    if circle.canRemove { Text("Remove").tag(BulkEditDraft.CircleChange?.some(.remove)) }
                }
                .accessibilityIdentifier("bulk-edit-circle")
            }
            HStack {
                TextField("New Circle", text: $draft.typedCircle)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("bulk-edit-new-circle")
                Button("Add", action: add)
                    .disabled(ContactResource.circle(named: draft.typedCircle, among: []) == nil)
                    .accessibilityIdentifier("bulk-edit-add-circle")
            }
        } header: {
            Text("Circles")
        } footer: {
            switch problem {
            case .circleTooLong, .tooManyCircles: ProblemText(problem)
            default: EmptyView()
            }
        }
    }

    private func add() { draft.addTypedCircle(among: choices.map(\.name)) }
}

private struct TextSection: View {
    @Binding var draft: BulkEditDraft
    let fields: [BulkTextField]
    let problem: BulkEditDraft.Problem?

    var body: some View {
        Section {
            ForEach(fields, id: \.self) { field in
                VStack(alignment: .leading) {
                    TextRow(title: field.label, text: Binding(get: { draft.text[field] ?? "" },
                                                              set: { draft.text[field] = $0.isEmpty ? nil : $0 }),
                            id: field.rawValue, editor: "bulk-edit", multiline: field.maxLength > 200)
                    if problem == .textTooLong(field) { ProblemText(problem) }
                }
            }
            Toggle("Replace Existing Values", isOn: $draft.replacesValues)
                .accessibilityIdentifier("bulk-edit-replace")
        } header: {
            Text("Set Fields")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        var sentences = ["An empty field changes nothing."]
        sentences.append(draft.replacesValues ? "The contacts lose what they have now in the fields that you fill in."
            : "A contact that has a value in a field keeps it.")
        if fields.contains(.city) { sentences.append("The city goes into the first address.") }
        if fields.contains(where: \.changesJob) {
            let names = fields.filter(\.changesJob).map(\.label).formatted(.list(type: .and))
            sentences.append("Meerkat also puts \(names) into the current job.")
        }
        return sentences.joined(separator: " ")
    }
}
