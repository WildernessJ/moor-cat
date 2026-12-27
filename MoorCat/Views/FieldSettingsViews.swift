import SwiftUI

/// Which contact fields the account uses, and whether a contact page shows the empty ones. Each
/// switch moves at once; `FieldSettingsEditor` sends the change, and Settings shows its alert.
struct ContactFieldsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let settings = model.fieldSettings
        Form {
            Section {
                Toggle("Hide Empty Fields", isOn: Binding(get: { settings.hidesEmpty }, set: { hides in
                    model.fieldSettingsEditor?.change(.hidesEmpty(hides))
                }))
                .accessibilityIdentifier("hide-empty-fields")
            } footer: {
                Text("A contact page leaves out the fields with no value.")
            }
            Section {} footer: {
                Text("A field that is off is hidden. Its data is kept.")
            }
            ForEach(Self.groups, id: \.self) { group in
                Section {
                    ForEach(settings.fields(in: group), id: \.self) { field in
                        Toggle(field.label, isOn: Binding(get: { settings.enabled.contains(field) }, set: { isOn in
                            model.fieldSettingsEditor?.change(.field(field, on: isOn))
                        }))
                        .accessibilityIdentifier("contact-field-\(field.rawValue)")
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    if group == Self.groups.last { Text(FieldSettingsSection.perAccount) }
                }
            }
        }
        .navigationTitle("Contact Fields")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let groups: [DetailGroup] = [.communication, .name, .work, .personal, .about]
}

/// The account's custom field names in their order: add, rename on tap, remove behind a swipe.
struct CustomFieldsView: View {
    @Environment(AppModel.self) private var model
    @State private var naming: CustomFieldNaming?

    var body: some View {
        Form {
            Section {
                ForEach(model.fieldSettings.customFieldNames, id: \.self) { name in
                    CustomFieldRow(name: name, contacts: model.directory.contactCount(withCustomField: name),
                                   rename: { naming = .rename(name) },
                                   remove: { model.fieldSettingsEditor?.change(.customFields(.remove(name))) })
                }
                Button("Add Custom Field", systemImage: "plus") { naming = .add }
                    .accessibilityIdentifier("custom-field-add")
            } footer: {
                Text("Every contact has these fields, in this order. \(FieldSettingsSection.perAccount)")
            }
        }
        .navigationTitle("Custom Fields")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $naming) { CustomFieldNameSheet(naming: $0) }
    }
}

private struct CustomFieldRow: View {
    let name: String
    /// How many contacts hold a value under the name.
    let contacts: Int
    let rename: () -> Void
    /// Runs after the row's confirmation.
    let remove: () -> Void
    @State private var confirmingRemove = false

    var body: some View {
        // Color.primary, not .primary: inside a Button, .primary resolves to the tint.
        Button(action: rename) { Text(name).foregroundStyle(Color.primary) }
            .accessibilityHint("Renames the field")
            // Not a full swipe, and no destructive role: with it, the row animates away before the
            // confirmation.
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", systemImage: "trash") { confirmingRemove = true }
                    .tint(.red)
            }
            .contextMenu {
                Button("Rename", systemImage: "pencil", action: rename)
                Button("Remove", systemImage: "trash", role: .destructive) { confirmingRemove = true }
            }
            // On the row, not the list: the dialog's arrow points at what it is attached to.
            .confirmationDialog("Remove “\(name)”?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove Custom Field", role: .destructive, action: remove)
                    .accessibilityIdentifier("custom-field-confirm-remove")
            } message: {
                Text(CustomFieldName.keptValuesNote(name, contacts: contacts) ?? "No contact has a value for this field.")
            }
            .accessibilityIdentifier("custom-field-row")
    }
}

private enum CustomFieldNaming: Hashable, Identifiable {
    case add
    case rename(String)

    var id: Self { self }
}

/// One text field for a custom field's name.
private struct CustomFieldNameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typed: String
    @FocusState private var isFocused: Bool
    /// The name to replace; nil for a new field.
    private let old: String?

    init(naming: CustomFieldNaming) {
        old = if case .rename(let name) = naming { name } else { nil }
        _typed = State(initialValue: old ?? "")
    }

    var body: some View {
        let change = change
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $typed)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("custom-field-name")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if case .failure(let problem) = change, typed != old ?? "" { Text(problem.message) }
                        if let old, let note = CustomFieldName.keptValuesNote(
                            old, contacts: model.directory.contactCount(withCustomField: old)) { Text(note) }
                    }
                }
            }
            .navigationTitle(old == nil ? "New Field" : "Rename Field")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled((try? change.get()) == nil)
                        .accessibilityIdentifier("custom-field-save")
                }
            }
        }
        .onAppear { isFocused = true }
    }

    /// What Save sends; no change when the name is the old one.
    private var change: Result<CustomFieldsChange?, CustomFieldName.Problem> {
        Result { () throws(CustomFieldName.Problem) in
            let name = try CustomFieldName.checked(typed, among: model.fieldSettings.customFieldNames, replacing: old)
            guard let old else { return .add(name) }
            return name == old ? nil : .rename(old, to: name)
        }
    }

    private func save() {
        guard case .success(let change?) = change else { return }
        model.fieldSettingsEditor?.change(.customFields(change))
        dismiss()
    }
}

/// The links in Settings to both screens.
struct FieldSettingsSection: View {
    static let perAccount = "These settings belong to your Meerkat account, so they also change in the web app."

    var body: some View {
        Section {
            NavigationLink("Contact Fields") { ContactFieldsView() }
                .accessibilityIdentifier("settings-contact-fields")
            NavigationLink("Custom Fields") { CustomFieldsView() }
                .accessibilityIdentifier("settings-custom-fields")
        } header: {
            Text("Fields")
        } footer: {
            Text(Self.perAccount)
        }
    }
}
