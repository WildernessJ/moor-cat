import SwiftUI

/// Which contact fields and page sections the account uses, and whether a contact page shows the
/// empty fields. Each switch moves at once; `FieldSettingsEditor` sends the change, and Settings
/// shows its alert.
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
                    if group == Self.groups.last, settings.release == .v1 { Text(FieldSettingsSection.perAccount) }
                }
            }
            if settings.release == .v2 {
                Section {
                    ForEach(ContactTab.allCases, id: \.self) { tab in
                        Toggle(tab.label, isOn: Binding(get: { !settings.hiddenTabs.contains(tab) }, set: { isOn in
                            model.fieldSettingsEditor?.change(.tab(tab, on: isOn))
                        }))
                        .accessibilityIdentifier("contact-tab-\(tab.rawValue)")
                    }
                } header: {
                    Text("Contact Page Sections")
                } footer: {
                    Text(FieldSettingsSection.perAccount)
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

/// The contact that represents the user, from Meerkat 2.0: a pick from the directory, and Remove.
struct SelfContactSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let marked = model.fieldSettings.selfContact
        Section {
            NavigationLink {
                ParticipantPicker(chosen: chosen, title: "Me", single: true)
            } label: {
                LabeledContent("Contact", value: marked.map(name) ?? "None")
            }
            .accessibilityIdentifier("settings-self-contact")
            if marked != nil {
                Button("Remove Mark", role: .destructive) { model.fieldSettingsEditor?.change(.selfContact(nil)) }
                    .accessibilityIdentifier("settings-self-contact-remove")
            }
        } header: {
            Text("Me")
        } footer: {
            Text("The contact that represents you gets a “Me” badge, and its birthday is left out of the upcoming birthdays.")
        }
    }

    private func name(_ id: ContactID) -> String {
        model.directory.person(id)?.displayName ?? "A contact not on this phone yet"
    }

    /// The picker's one choice.
    private var chosen: Binding<Set<ContactID>> {
        Binding(get: { Set(model.fieldSettings.selfContact.map { [$0] } ?? []) }, set: { chosen in
            if let id = chosen.first { model.fieldSettingsEditor?.change(.selfContact(id)) }
        })
    }
}

/// The link in Settings to the birthday filter, from Meerkat 2.0.
struct BirthdayFilterSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let filter = model.fieldSettings.birthdayFilter
        Section {
            NavigationLink {
                BirthdayFilterView(saved: filter)
            } label: {
                LabeledContent("Birthday Filter", value: filter.label)
            }
            .accessibilityIdentifier("settings-birthday-filter")
        } header: {
            Text("Birthdays")
        } footer: {
            Text("Whose birthdays are on the Birthdays tab and in the widget.")
        }
    }
}

/// The three modes, then the circles. A mode needs a circle, so the choices wait in a draft for Save.
struct BirthdayFilterView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BirthdayFilterDraft

    init(saved: BirthdayFilter) {
        _draft = State(initialValue: BirthdayFilterDraft(saved))
    }

    var body: some View {
        let saved = model.fieldSettings.birthdayFilter
        Form {
            Section {
                ForEach(BirthdayFilterDraft.Mode.allCases, id: \.self) { mode in
                    CheckmarkRow(title: mode.title, isOn: draft.mode == mode) { draft.mode = mode }
                        .accessibilityIdentifier("birthday-filter-\(mode)")
                }
            } footer: {
                Text("The filter belongs to your Meerkat account. It also changes the birthdays in the web app and in "
                    + "Meerkat's reminder email. Relatives who are not contacts are always listed.")
            }
            if draft.mode != .all {
                let choices = draft.choices(inUse: model.directory.circles, saved: saved)
                Section {
                    ForEach(choices, id: \.self) { choice in
                        CheckmarkRow(title: choice.circle,
                                     caption: choice.isInUse ? nil : "No contact in your list has this circle.",
                                     isOn: draft.isChosen(choice.circle)) { draft.toggle(choice.circle) }
                            .accessibilityIdentifier("birthday-filter-circle")
                    }
                } header: {
                    Text("Circles")
                } footer: {
                    if choices.isEmpty {
                        Text("None of your contacts has a circle.")
                    } else if draft.filter == nil {
                        Text("Choose at least one circle.")
                    }
                }
            }
        }
        .navigationTitle("Birthday Filter")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let filter = draft.filter else { return }
                    model.fieldSettingsEditor?.change(.birthdayFilter(filter))
                    dismiss()
                }
                .disabled(draft.filter == nil || draft.filter == saved)
                .accessibilityIdentifier("birthday-filter-save")
            }
        }
    }
}

private extension BirthdayFilterDraft.Mode {
    var title: String {
        switch self {
        case .all: "All Contacts"
        case .only: "Only These Circles"
        case .except: "All Except These Circles"
        }
    }
}

/// A choice in a `Form`. A tap anywhere on the row makes it.
private struct CheckmarkRow: View {
    let title: String
    var caption: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    if let caption {
                        Text(caption)
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
