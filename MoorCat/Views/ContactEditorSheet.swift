import SwiftUI

/// Edits one contact's fields, custom fields and circles, or makes a new contact. The sections
/// follow the contact page, and a field shows when the account enables it, as there. Like
/// `NoteEditorSheet`, the editor owns every request, and Save and Delete run in their own `Task`.
struct ContactEditorSheet: View {
    @Bindable var editor: RecordEditor<ContactResource>
    /// False where no page can show the reminder's progress and alert.
    var offersBirthdayReminder = true
    /// Gets the saved contact's id before the sheet closes, and whether a new contact's birthday
    /// reminder switch was on.
    var onSaved: (ContactID, _ addsBirthdayReminder: Bool) -> Void = { _, _ in }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    /// The web app's "Create birthday reminder" switch, off until the user turns it on.
    @State private var addsBirthdayReminder = false

    var body: some View {
        NavigationStack {
            Group {
                if editor.phase == .opening {
                    ProgressView()
                } else {
                    form
                }
            }
            .navigationTitle(editor.isNew ? "New Contact" : "Edit Contact")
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
                            .accessibilityIdentifier("contact-editor-save")
                    }
                }
            }
            .editorAlert(editor, noun: "contact", dismiss: dismiss)
            .confirmationDialog(deleteConfirmation.title, isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Contact", role: .destructive) { Task { await editor.delete() } }
                    .accessibilityIdentifier("contact-editor-confirm-delete")
            } message: {
                Text(deleteConfirmation.message)
            }
        }
        .interactiveDismissDisabled(editor.hasChanges || editor.phase == .saving || editor.phase == .deleting)
        .task { await editor.open() }
        .onChange(of: editor.phase) { _, phase in
            guard phase == .finished else { return }
            if let key = editor.savedKey { onSaved(key, addsBirthdayReminder && editor.draft.birthday != nil) }
            dismiss()
        }
    }

    private var form: some View {
        let settings = model.fieldSettings
        let shows = { (field: ContactField) in settings.enabled.contains(field) }
        return Form {
            Section {
                TextRow(title: "First Name", text: $editor.draft.firstName, id: "first-name")
                TextRow(title: "Last Name", text: $editor.draft.lastName, id: "last-name")
                TextRow(title: "Nickname", text: $editor.draft.nickname, id: "nickname")
                if shows(.prefix) { TextRow(title: "Prefix", text: $editor.draft.prefix, id: "prefix") }
                if shows(.middleName) { TextRow(title: "Middle Name", text: $editor.draft.middleName, id: "middle-name") }
                if shows(.suffix) { TextRow(title: "Suffix", text: $editor.draft.suffix, id: "suffix") }
            } header: {
                Text("Name")
            } footer: {
                if editor.hasChanges, let problem = editor.problems.first { Text(problem) }
            }
            if shows(.emails) { ValueListSection(list: .emails, items: $editor.draft.emails) }
            if shows(.phones) { ValueListSection(list: .phones, items: $editor.draft.phones) }
            if shows(.addresses) { AddressSection(addresses: $editor.draft.addresses) }
            if shows(.urls) { ValueListSection(list: .urls, items: $editor.draft.urls) }
            if shows(.impps) { ValueListSection(list: .impps, items: $editor.draft.impps) }
            if shows(.workInformation) {
                Section("Work") {
                    TextRow(title: "Work Information", text: $editor.draft.workInformation, id: "work-information",
                            multiline: true)
                }
            }
            if shows(.gender) {
                Section("Personal") {
                    switch settings.release {
                    case .v1: GenderPicker(gender: $editor.draft.gender)
                    case .v2:
                        GenderField(gender: $editor.draft.gender)
                        TextRow(title: "Pronouns", text: $editor.draft.pronouns, id: "pronouns")
                    }
                }
            }
            if shows(.birthday) {
                Section("Birthday") {
                    PartialDateRows(title: "Birthday", date: $editor.draft.birthday, id: "birthday")
                    if offersBirthdayReminder, editor.isNew, editor.draft.birthday != nil {
                        Toggle("Birthday Reminder", isOn: $addsBirthdayReminder)
                            .accessibilityIdentifier("contact-editor-birthday-reminder")
                    }
                }
            }
            if shows(.anniversary) && editor.offersAnniversary {
                Section("Anniversary") {
                    PartialDateRows(title: "Anniversary", date: $editor.draft.anniversary, id: "anniversary")
                }
            }
            if shows(.isDeceased) {
                Section("Deceased") {
                    Toggle("Deceased", isOn: deceased)
                        .accessibilityIdentifier("contact-editor-deceased")
                    if editor.draft.isDeceased {
                        PartialDateRows(title: "Date of Death", date: $editor.draft.deceasedDate, id: "deceased-date",
                                        yearOptional: false, latest: .now)
                    }
                }
            }
            if !settings.enabled.isDisjoint(with: settings.fields(in: .about)) {
                Section("About") {
                    if shows(.howWeMet) {
                        TextRow(title: "How We Met", text: $editor.draft.howWeMet, id: "how-we-met", multiline: true)
                    }
                    if shows(.foodPreference) {
                        TextRow(title: "Food Preferences", text: $editor.draft.foodPreference, id: "food-preference",
                                multiline: true)
                    }
                    if shows(.contactInformation) {
                        TextRow(title: "Additional Contact Information", text: $editor.draft.contactInformation,
                                id: "contact-information", multiline: true)
                    }
                    if shows(.note) {
                        TextRow(title: "Note", text: $editor.draft.note, id: "note", multiline: true)
                    }
                }
            }
            if !settings.customFieldNames.isEmpty {
                Section("Custom Fields") {
                    ForEach(settings.customFieldNames, id: \.self) { name in
                        TextRow(title: name, text: customField(name), id: "custom-field", multiline: true)
                    }
                }
            }
            CirclesSection(circles: $editor.draft.circles, known: model.directory.circles)
            if editor.phase == .deleting {
                Section { ProgressView("Deleting…") }
            } else if editor.canDelete {
                Section {
                    Button("Delete Contact", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("contact-editor-delete")
                }
            }
        }
        // With the keyboard still up, a menu lower down closes and the form jumps back to the focused field.
        .scrollDismissesKeyboard(.immediately)
        .disabled(!editor.isEditable)
    }

    private var deleteConfirmation: (title: String, message: String) {
        ContactResource.deleteConfirmation(name: editor.record?.displayName ?? "this contact",
                                           on: model.fieldSettings.release)
    }

    /// Off clears the date, as Meerkat's web UI does on save.
    private var deceased: Binding<Bool> {
        Binding(get: { editor.draft.isDeceased }, set: { isDeceased in
            editor.draft.isDeceased = isDeceased
            if !isDeceased { editor.draft.deceasedDate = nil }
        })
    }

    /// An emptied field leaves the map, as the draft holds no empty values.
    private func customField(_ name: String) -> Binding<String> {
        Binding(get: { editor.draft.customFields[name] ?? "" },
                set: { editor.draft.customFields[name] = $0.isEmpty ? nil : $0 })
    }
}

/// A text field under its name, the way the contact page shows a value under its label, so a
/// filled field still says what it holds.
struct TextRow: View {
    let title: String
    @Binding var text: String
    let id: String
    var editor = "contact-editor"
    var multiline = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            // No placeholder: the name above says it.
            Group {
                if multiline {
                    TextField(title, text: $text, prompt: Text(""), axis: .vertical)
                        .lineLimit(1...8)
                } else {
                    TextField(title, text: $text, prompt: Text(""))
                }
            }
            .accessibilityIdentifier("\(editor)-\(id)")
        }
    }
}

/// The four lists of a label and one value, in the contact page's words.
private enum ValueList {
    case emails, phones, urls, impps

    var title: String {
        switch self {
        case .emails: "Email"
        case .phones: "Phone"
        case .urls: "Website"
        case .impps: "Messaging"
        }
    }

    /// Meerkat's web UI defaults for a new row. A messaging row's label is the service, typed.
    var newLabel: String {
        switch self {
        case .emails, .urls: "home"
        case .phones: "cell"
        case .impps: ""
        }
    }

    var prompt: String {
        switch self {
        case .emails: "Email"
        case .phones: "Phone"
        case .urls: "Website"
        case .impps: "Handle"
        }
    }

    var keyboard: UIKeyboardType {
        switch self {
        case .emails: .emailAddress
        case .phones: .phonePad
        case .urls: .URL
        case .impps: .default
        }
    }

    var contentType: UITextContentType? {
        switch self {
        case .emails: .emailAddress
        case .phones: .telephoneNumber
        case .urls: .URL
        case .impps: nil
        }
    }

    var id: String {
        switch self {
        case .emails: "email"
        case .phones: "phone"
        case .urls: "website"
        case .impps: "messaging"
        }
    }
}

private struct ValueListSection: View {
    let list: ValueList
    @Binding var items: [LabeledValue]

    var body: some View {
        Section(list.title) {
            ForEach(items.indices, id: \.self) { index in
                ValueRow(list: list, item: $items.element(index, else: LabeledValue(label: "", value: "")))
            }
            .onDelete { items.remove(atOffsets: $0) }
            Button("Add \(list.title)", systemImage: "plus") {
                items.append(LabeledValue(label: list.newLabel, value: ""))
            }
            .accessibilityIdentifier("contact-editor-add-\(list.id)")
        }
    }
}

private struct ValueRow: View {
    let list: ValueList
    @Binding var item: LabeledValue
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var serviceWidth: CGFloat = 110

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            if list == .impps {
                TextField("Service", text: $item.label)
                    .textInputAutocapitalization(.never)
                    .frame(maxWidth: large ? .infinity : serviceWidth, alignment: .leading)
                    .accessibilityIdentifier("contact-editor-messaging-service")
            } else {
                LabelPicker(label: $item.label)
            }
            TextField(list.prompt, text: $item.value)
                .keyboardType(list.keyboard)
                .textContentType(list.contentType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                // An address or handle is an identifier: no hyphens at large text sizes (#84).
                .typesettingLanguage(Locale.Language(identifier: "zxx"))
                .accessibilityIdentifier("contact-editor-\(list.id)")
        }
    }
}

/// Meerkat's label choices, shown as the contact page shows a label, plus the row's own.
private struct LabelPicker: View {
    @Binding var label: String

    var body: some View {
        Picker("Label", selection: $label) {
            ForEach(ContactResource.labelChoices(keeping: label), id: \.self) { choice in
                Text(choice.isEmpty ? "No Label" : choice.capitalized).tag(choice)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}

private struct AddressSection: View {
    @Binding var addresses: [PostalAddress]

    var body: some View {
        Section("Address") {
            ForEach(addresses.indices, id: \.self) { index in
                AddressFields(address: $addresses.element(
                    index, else: PostalAddress(label: "", street: "", city: "", region: "", postal: "", country: "")))
            }
            .onDelete { addresses.remove(atOffsets: $0) }
            Button("Add Address", systemImage: "plus") {
                addresses.append(PostalAddress(label: "home", street: "", city: "", region: "", postal: "", country: ""))
            }
            .accessibilityIdentifier("contact-editor-add-address")
        }
    }
}

private struct AddressFields: View {
    @Binding var address: PostalAddress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabelPicker(label: $address.label)
            Divider()
            TextField("Street", text: $address.street, axis: .vertical)
                .textContentType(.fullStreetAddress)
            Divider()
            TextField("City", text: $address.city)
                .textContentType(.addressCity)
            Divider()
            TextField("Region", text: $address.region)
                .textContentType(.addressState)
            Divider()
            TextField("Postal Code", text: $address.postal)
                .textContentType(.postalCode)
            Divider()
            TextField("Country", text: $address.country)
                .textContentType(.countryName)
        }
        .padding(.vertical, 4)
    }
}

/// Any text, or a pick from Meerkat's built-in genders, as in the web UI of Meerkat 2.0. A built-in
/// gender shows and is typed as its label.
private struct GenderField: View {
    @Binding var gender: String

    var body: some View {
        HStack {
            TextRow(title: "Gender", text: Binding(get: { genderLabel(gender) }, set: { gender = genderValue(typed: $0) }),
                    id: "gender")
            Menu {
                ForEach(builtInGenders, id: \.self) { value in
                    Button(genderLabel(value)) { gender = value }
                }
            } label: {
                Image(systemName: "chevron.up.chevron.down")
            }
            .accessibilityLabel("Choose a Gender")
            .accessibilityIdentifier("contact-editor-gender-presets")
        }
    }
}

/// One of Meerkat's built-in genders: all that Meerkat 1.8.0 stores for a contact, and any release
/// for a relationship.
struct GenderPicker: View {
    @Binding var gender: String

    var body: some View {
        Picker("Gender", selection: $gender) {
            Text("Not Set").tag("")
            // A value Meerkat doesn't know stays a choice.
            ForEach(builtInGenders.contains(gender) || gender.isEmpty ? builtInGenders : builtInGenders + [gender],
                    id: \.self) { value in
                Text(genderLabel(value)).tag(value)
            }
        }
        .accessibilityIdentifier("contact-editor-gender")
    }
}

/// A date that Meerkat can store without its year: a picker, Year Unknown where the field allows
/// it, and Remove when `removable`; or Add when there is none.
struct PartialDateRows: View {
    let title: String
    @Binding var date: PartialDate?
    let id: String
    var yearOptional = true
    var removable = true
    /// The latest day the picker offers, for a date that can't be in the future.
    var latest: Date?

    var body: some View {
        if let current = date {
            picker(current)
            if yearOptional {
                Toggle("Year Unknown", isOn: Binding(get: { current.year == nil }, set: { unknown in
                    date = PartialDate(current.pickerDay, yearKnown: !unknown)
                }))
                .accessibilityLabel("\(title): Year Unknown")
                .accessibilityIdentifier("contact-editor-\(id)-year-unknown")
            }
            if removable {
                Button("Remove \(title)", role: .destructive) { date = nil }
            }
        } else {
            Button("Add \(title)", systemImage: "plus") {
                date = PartialDate(CalendarDay(.now, in: .current), yearKnown: true)
            }
            .accessibilityIdentifier("contact-editor-add-\(id)")
        }
    }

    /// A date picker always shows a year, so a date without one gets month and day pickers.
    @ViewBuilder private func picker(_ current: PartialDate) -> some View {
        let selection = Binding(get: { current.pickerDay.pickerDate }, set: { picked in
            date = PartialDate(CalendarDay(picked, in: .current), yearKnown: true)
        })
        Group {
            if current.year == nil {
                MonthDayPicker(title: title, date: current) { date = $0 }
            } else if let latest {
                DatePicker(title, selection: selection, in: ...latest, displayedComponents: .date)
            } else {
                DatePicker(title, selection: selection, displayedComponents: .date)
            }
        }
        .accessibilityIdentifier("contact-editor-\(id)")
    }
}

/// A day of the year with no year: Meerkat's `--MM-DD`.
struct MonthDayPicker: View {
    let title: String
    let date: PartialDate
    let set: (PartialDate) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// This phone's names for the Gregorian months, January first.
    static let months: [String] = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        return calendar.monthSymbols
    }()

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            Text(title)
            if !large { Spacer() }
            layout {
                // Fixed, or the menu wraps the month name instead of taking room.
                Picker("Month", selection: Binding(get: { date.month }, set: { month in
                    set(Self.day(month: month, day: min(date.day, daysIn(month: month, year: nil))))
                })) {
                    ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag($0) }
                }
                .fixedSize()
                Picker("Day", selection: Binding(get: { date.day }, set: { set(Self.day(month: date.month, day: $0)) })) {
                    ForEach(1...daysIn(month: date.month, year: nil), id: \.self) { Text("\($0)").tag($0) }
                }
                .fixedSize()
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    private static func day(month: Int, day: Int) -> PartialDate {
        PartialDate(CalendarDay(2000, month, day), yearKnown: false)
    }
}

/// One toggle per circle: the directory's, and each circle this contact had while the sheet was
/// open, so turning one off keeps its toggle. A typed name joins a circle.
private struct CirclesSection: View {
    @Binding var circles: [String]
    let known: [String]
    @State private var held: [String] = []
    @State private var newCircle = ""

    var body: some View {
        let choices = known + held.filter { !known.contains($0) }
        Section("Circles") {
            ForEach(choices, id: \.self) { circle in
                Toggle(circle, isOn: Binding(get: { circles.contains(circle) }, set: { isOn in
                    if isOn, !circles.contains(circle) { circles.append(circle) }
                    if !isOn { circles.removeAll { $0 == circle } }
                }))
                .accessibilityIdentifier("contact-editor-circle")
            }
            HStack {
                TextField("New Circle", text: $newCircle)
                    .submitLabel(.done)
                    .onSubmit { add(among: choices) }
                    .accessibilityIdentifier("contact-editor-new-circle")
                Button("Add") { add(among: choices) }
                    .disabled(ContactResource.circle(named: newCircle, among: []) == nil)
                    .accessibilityIdentifier("contact-editor-add-circle")
            }
        }
        .onChange(of: circles, initial: true) { _, circles in
            held += circles.filter { !held.contains($0) }
        }
    }

    private func add(among choices: [String]) {
        guard let circle = ContactResource.circle(named: newCircle, among: choices + circles) else { return }
        if !circles.contains(circle) { circles.append(circle) }
        newCircle = ""
    }
}

extension PartialDate {
    /// The day a picker shows. A date without its year shows in 2000, a leap year, so 29 February fits.
    var pickerDay: CalendarDay { CalendarDay(year ?? 2000, month, day) }
}

private extension Binding {
    /// One element of an array binding, read safely: SwiftUI can read a deleted row's binding once
    /// more while the row animates away.
    func element<Element: Sendable>(_ index: Int, else placeholder: Element) -> Binding<Element> where Value == [Element] {
        Binding<Element>(
            get: { wrappedValue.indices.contains(index) ? wrappedValue[index] : placeholder },
            set: { if wrappedValue.indices.contains(index) { wrappedValue[index] = $0 } }
        )
    }
}
