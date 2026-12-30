import Foundation

/// The contact fields Meerkat's web UI can switch on and off (`CONTACT_FIELDS` in its frontend),
/// in its order, from every supported release. Raw values are Meerkat's keys.
enum ContactField: String, CaseIterable, Sendable {
    case emails, phones, addresses, urls, impps
    case prefix, middleName = "middle_name", suffix, nickname
    case organization, department, jobTitle = "job_title", role, workInformation = "work_information"
    case gender, birthday, anniversary, isDeceased = "is_deceased"
    case howWeMet = "how_we_met", foodPreference = "food_preference", contactInformation = "contact_information", note

    var group: DetailGroup {
        switch self {
        case .emails, .phones, .addresses, .urls, .impps: .communication
        case .prefix, .middleName, .suffix, .nickname: .name
        case .organization, .department, .jobTitle, .role, .workInformation: .work
        case .gender, .birthday, .anniversary, .isDeceased: .personal
        case .howWeMet, .foodPreference, .contactInformation, .note: .about
        }
    }

    /// The field's name in Settings and on the contact page.
    var label: String {
        switch self {
        case .emails: "Email"
        case .phones: "Phone"
        case .addresses: "Address"
        case .urls: "Websites"
        case .impps: "Messaging"
        case .prefix: "Prefix"
        case .middleName: "Middle Name"
        case .suffix: "Suffix"
        case .nickname: "Nickname"
        case .organization: "Organization"
        case .department: "Department"
        case .jobTitle: "Job Title"
        case .role: "Role"
        case .workInformation: "Work Information"
        case .gender: "Gender"
        case .birthday: "Birthday"
        case .anniversary: "Anniversary"
        case .isDeceased: "Deceased"
        case .howWeMet: "How We Met"
        case .foodPreference: "Food Preferences"
        case .contactInformation: "Additional Contact Information"
        case .note: "Note"
        }
    }
}

private extension ContactField {
    static func known(_ keys: [String]) -> Set<ContactField> { Set(keys.compactMap(ContactField.init(rawValue:))) }
}

/// The contact page sections that Meerkat 2.0 lets an account hide (`OPTIONAL_CONTACT_TABS` in its
/// frontend) and that the app shows. Raw values are Meerkat's keys.
enum ContactTab: String, CaseIterable, Sendable {
    case employmentHistory = "employment_history"
    case gifts

    var label: String {
        switch self {
        case .employmentHistory: DetailGroup.employment.title
        case .gifts: "Gifts"
        }
    }

    fileprivate static func known(_ keys: [String]) -> Set<ContactTab> { Set(keys.compactMap(ContactTab.init(rawValue:))) }
}

enum DetailGroup: Hashable, Sendable {
    case communication, name, work, employment, personal, about, custom

    var title: String {
        switch self {
        case .communication: "Communication"
        case .name: "Name"
        case .work: "Work"
        case .employment: "Employment History"
        case .personal: "Personal"
        case .about: "About"
        case .custom: "Custom Fields"
        }
    }
}

/// The account's field settings as `GET /users/me` sends them: all but the birthday filter.
struct StoredFieldSettings: Hashable, Sendable {
    let release: MeerkatRelease
    /// Meerkat's keys, with those Moor Cat doesn't know.
    let enabled: [String]
    let customFieldNames: [String]
    let hidesEmpty: Bool
    /// Meerkat's keys, with those Moor Cat doesn't know. Empty before Meerkat 2.0.
    let hiddenTabs: [String]
    /// Nil before Meerkat 2.0.
    let selfContact: ContactID?

    /// Null enabled keys mean that the account never chose: Meerkat's default.
    init(release: MeerkatRelease, enabled: [String]?, customFieldNames: [String]?, hidesEmpty: Bool,
         hiddenTabs: [String], selfContact: ContactID?) {
        self.release = release
        self.enabled = enabled ?? release.defaultContactFields.map(\.rawValue)
        self.customFieldNames = customFieldNames ?? []
        self.hidesEmpty = hidesEmpty
        self.hiddenTabs = hiddenTabs
        self.selfContact = selfContact
    }
}

/// What Meerkat says about the account: its release, the field choices, the hidden contact page
/// sections, the contact that is the user, and the birthday filter.
struct FieldSettings: Hashable, Sendable {
    let release: MeerkatRelease
    /// Never holds a field that the release lacks.
    fileprivate(set) var enabled: Set<ContactField> {
        didSet { enabled.formIntersection(release.contactFields) }
    }
    /// Custom fields are never switched off; this is their display order.
    fileprivate(set) var customFieldNames: [String]
    /// False: the contact page shows an enabled field with no value as "—".
    fileprivate(set) var hidesEmpty: Bool
    fileprivate(set) var hiddenTabs: Set<ContactTab>
    /// The contact that represents the user, if they marked one. It can name a contact that the
    /// snapshot lacks.
    fileprivate(set) var selfContact: ContactID?
    /// Always `all` before Meerkat 2.0.
    fileprivate(set) var birthdayFilter: BirthdayFilter

    /// What the screens use before the first snapshot: an account on 1.8.0 that never chose.
    static let `default` = FieldSettings(StoredFieldSettings(release: .v1, enabled: nil, customFieldNames: nil,
                                                             hidesEmpty: false, hiddenTabs: [], selfContact: nil),
                                         birthdayFilter: .all)

    init(release: MeerkatRelease, enabled: Set<ContactField>, customFieldNames: [String], hidesEmpty: Bool,
         hiddenTabs: Set<ContactTab>, selfContact: ContactID?, birthdayFilter: BirthdayFilter) {
        self.release = release
        self.enabled = enabled.intersection(release.contactFields)
        self.customFieldNames = customFieldNames
        self.hidesEmpty = hidesEmpty
        self.hiddenTabs = hiddenTabs
        self.selfContact = selfContact
        self.birthdayFilter = birthdayFilter
    }

    /// Keys Moor Cat doesn't know are dropped, as the web UI does.
    init(_ stored: StoredFieldSettings, birthdayFilter: BirthdayFilter) {
        self.init(release: stored.release, enabled: ContactField.known(stored.enabled),
                  customFieldNames: stored.customFieldNames, hidesEmpty: stored.hidesEmpty,
                  hiddenTabs: ContactTab.known(stored.hiddenTabs), selfContact: stored.selfContact,
                  birthdayFilter: birthdayFilter)
    }

    /// The birthday to show, or nil when the account switched the birthday field off. This covers
    /// relatives' birthdays too, which Meerkat's web UI shows whatever the setting (#60).
    func shownBirthday(_ birthday: PartialDate?) -> PartialDate? {
        enabled.contains(.birthday) ? birthday : nil
    }

    /// The gender label to show, or nil when there is none or the gender field is off.
    func shownGender(_ gender: String) -> String? {
        guard enabled.contains(.gender), !gender.isEmpty else { return nil }
        return genderLabel(gender)
    }
}

extension FieldSettings {
    /// These settings with one of them as the server now holds it.
    func replacing(_ value: FieldSettingValue) -> FieldSettings {
        var settings = self
        switch value {
        case .enabled(let keys): settings.enabled = ContactField.known(keys)
        case .customFieldNames(let names): settings.customFieldNames = names
        case .hidesEmpty(let hidesEmpty): settings.hidesEmpty = hidesEmpty
        case .hiddenTabs(let keys): settings.hiddenTabs = ContactTab.known(keys)
        case .selfContact(let contact): settings.selfContact = contact
        case .birthdayFilter(let filter): settings.birthdayFilter = filter
        }
        return settings
    }

    /// The settings after Meerkat deletes the contact: it can no longer be the user.
    func forgetting(_ contact: ContactID) -> FieldSettings {
        selfContact == contact ? replacing(.selfContact(nil)) : self
    }

    /// The group's fields that this server has, in Meerkat's order.
    func fields(in group: DetailGroup) -> [ContactField] {
        release.contactFields.filter { $0.group == group }
    }
}

/// One of the settings, whole: what each of Meerkat's endpoints for them replaces.
enum FieldSettingValue: Hashable, Sendable {
    case enabled([String])
    case customFieldNames([String])
    case hidesEmpty(Bool)
    case hiddenTabs([String])
    case selfContact(ContactID?)
    case birthdayFilter(BirthdayFilter)
}

extension StoredFieldSettings {
    func holds(_ value: FieldSettingValue) -> Bool {
        switch value {
        case .enabled(let keys): keys == enabled
        case .customFieldNames(let names): names == customFieldNames
        case .hidesEmpty(let hidesEmpty): hidesEmpty == self.hidesEmpty
        case .hiddenTabs(let keys): keys == hiddenTabs
        case .selfContact(let contact): contact == selfContact
        // `GET /users/me` does not send it.
        case .birthdayFilter: false
        }
    }
}

/// One change to the field settings (ADR-0021). Applying a change twice gives what applying it once
/// does, so a change whose reply was lost can be sent again.
enum FieldSettingsChange: Hashable, Sendable {
    case field(ContactField, on: Bool)
    case hidesEmpty(Bool)
    case customFields(CustomFieldsChange)
    /// On shows the section. Only from Meerkat 2.0, as for `selfContact`.
    case tab(ContactTab, on: Bool)
    case selfContact(ContactID?)
    /// The whole filter, because a mode with no circle can't be stored. Only from Meerkat 2.0.
    case birthdayFilter(BirthdayFilter)

    /// What the screens show once the change is made.
    func applied(to settings: FieldSettings) -> FieldSettings {
        var settings = settings
        switch self {
        case .field(let field, on: true): settings.enabled.insert(field)
        case .field(let field, on: false): settings.enabled.remove(field)
        case .hidesEmpty(let hidesEmpty): settings.hidesEmpty = hidesEmpty
        case .customFields(let change): settings.customFieldNames = change.applied(to: settings.customFieldNames)
        case .tab(let tab, on: true): settings.hiddenTabs.remove(tab)
        case .tab(let tab, on: false): settings.hiddenTabs.insert(tab)
        case .selfContact(let contact): settings.selfContact = contact
        case .birthdayFilter(let filter): settings.birthdayFilter = filter
        }
        return settings
    }

    /// What to send. Keys that Moor Cat doesn't know stay in their places.
    func applied(to stored: StoredFieldSettings) -> FieldSettingValue {
        switch self {
        case .field(let field, on: true):
            .enabled(stored.enabled.contains(field.rawValue) ? stored.enabled : stored.enabled + [field.rawValue])
        case .field(let field, on: false): .enabled(stored.enabled.filter { $0 != field.rawValue })
        case .hidesEmpty(let hidesEmpty): .hidesEmpty(hidesEmpty)
        case .customFields(let change): .customFieldNames(change.applied(to: stored.customFieldNames))
        case .tab(let tab, on: true): .hiddenTabs(stored.hiddenTabs.filter { $0 != tab.rawValue })
        case .tab(let tab, on: false):
            .hiddenTabs(stored.hiddenTabs.contains(tab.rawValue) ? stored.hiddenTabs : stored.hiddenTabs + [tab.rawValue])
        case .selfContact(let contact): .selfContact(contact)
        case .birthdayFilter(let filter): .birthdayFilter(filter)
        }
    }
}

/// No case touches a contact: Meerkat keeps the values under the old name.
enum CustomFieldsChange: Hashable, Sendable {
    case add(String)
    case rename(String, to: String)
    case remove(String)

    func applied(to names: [String]) -> [String] {
        switch self {
        case .add(let name):
            return names.contains { CustomFieldName.same($0, name) } ? names : names + [name]
        case .rename(let old, let new):
            guard let index = names.firstIndex(of: old) else { return names }
            var renamed = names
            renamed.remove(at: index)
            guard !renamed.contains(where: { CustomFieldName.same($0, new) }) else { return names }
            renamed.insert(new, at: index)
            return renamed
        case .remove(let name):
            return names.filter { $0 != name }
        }
    }
}

enum CustomFieldName {
    /// Meerkat's `max=100` counts code points.
    static let maxLength = 100

    enum Problem: Error, Equatable {
        case empty, tooLong, taken

        var message: String {
            switch self {
            case .empty: "A custom field needs a name."
            case .tooLong: "A name can hold up to \(maxLength.formatted()) characters."
            case .taken: "Another custom field has this name."
            }
        }
    }

    /// The name to store. `old` is the name it replaces. Meerkat does not check for a second field
    /// with the same name; its web app does, whatever the letter case.
    static func checked(_ typed: String, among names: [String], replacing old: String? = nil) throws(Problem) -> String {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .empty }
        guard name.unicodeScalars.count <= maxLength else { throw .tooLong }
        guard !names.contains(where: { $0 != old && same($0, name) }) else { throw .taken }
        return name
    }

    static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    /// What a rename or removal does to the values of `contacts` contacts; nil when there are none.
    static func keptValuesNote(_ name: String, contacts: Int) -> String? {
        guard contacts > 0 else { return nil }
        return (contacts == 1 ? "1 contact has a value" : "\(contacts.formatted()) contacts have a value")
            + " for this field. Meerkat keeps the values under the old name “\(name)”, so they stop showing."
            + " They show again if that name returns."
    }
}

/// One value of a typed multi-value field. `label` is Meerkat's `type` (`home`, `cell`, a service
/// name for IMPP), and may be empty.
struct LabeledValue: Hashable, Sendable {
    var label: String
    var value: String
}

struct PostalAddress: Hashable, Sendable {
    var label: String
    var street: String
    var city: String
    var region: String
    var postal: String
    var country: String
}

/// Everything on a contact beyond the names, birthday and picture that `Person` holds itself.
struct ContactDetails: Hashable, Sendable {
    var emails: [LabeledValue] = []
    var phones: [LabeledValue] = []
    var addresses: [PostalAddress] = []
    var urls: [LabeledValue] = []
    var impps: [LabeledValue] = []
    var prefix = ""
    var middleName = ""
    var suffix = ""
    var organization = ""
    var department = ""
    var jobTitle = ""
    var role = ""
    var workInformation = ""
    /// One of `builtInGenders`, "", or from Meerkat 2.0 the user's own words.
    var gender = ""
    /// Empty before Meerkat 2.0. No default, so a decoder can't leave it out.
    var pronouns: String
    /// Gone in Meerkat 2.0.
    var anniversary: PartialDate?
    var isDeceased = false
    var deceasedDate: PartialDate?
    var howWeMet = ""
    var foodPreference = ""
    var contactInformation = ""
    /// One text about the contact, apart from the dated `notes`. Empty before Meerkat 2.0. No
    /// default, so a decoder can't leave it out.
    var note: String
    var customFields: [String: String] = [:]
    var employment = EmploymentHistory.empty
    var notes = ContactNotes.empty
    var reminders = ContactReminders.empty
    /// Empty before Meerkat 2.0, and in every reply about one contact: only the refresh and the
    /// contact's own list have them. No default, so a decoder can't leave them out.
    var lifeEvents: ContactLifeEvents
}

/// Meerkat's label for one of its gender values; a value it doesn't know shows as it is.
func genderLabel(_ gender: String) -> String {
    genderLabels[gender] ?? gender
}

/// Meerkat's own gender values, in its web UI's order.
let builtInGenders = ["male", "female", "other", "prefer_not_to_say"]

/// What Meerkat stores for a gender typed as `text`: the value of the built-in label it equals in
/// any letter case, else the text as it is.
func genderValue(typed text: String) -> String {
    builtInGenders.first { genderLabel($0).lowercased() == text.lowercased() } ?? text
}

private let genderLabels = [
    "male": "Male", "female": "Female", "other": "Other", "prefer_not_to_say": "Prefer not to say",
]
