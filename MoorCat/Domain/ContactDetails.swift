import Foundation

/// The contact fields Meerkat's web UI can switch on and off (`CONTACT_FIELDS` in its frontend),
/// in its order. Raw values are Meerkat's keys.
enum ContactField: String, CaseIterable, Sendable {
    case emails, phones, addresses, urls, impps
    case prefix, middleName = "middle_name", suffix, nickname
    case organization, department, jobTitle = "job_title", role, workInformation = "work_information"
    case gender, birthday, anniversary, isDeceased = "is_deceased"
    case howWeMet = "how_we_met", foodPreference = "food_preference", contactInformation = "contact_information"

    var group: DetailGroup {
        switch self {
        case .emails, .phones, .addresses, .urls, .impps: .communication
        case .prefix, .middleName, .suffix, .nickname: .name
        case .organization, .department, .jobTitle, .role, .workInformation: .work
        case .gender, .birthday, .anniversary, .isDeceased: .personal
        case .howWeMet, .foodPreference, .contactInformation: .about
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
        }
    }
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

/// The account's field settings as `GET /users/me` sends them.
struct StoredFieldSettings: Hashable, Sendable {
    /// Meerkat's keys, with those Moor Cat doesn't know.
    let enabled: [String]
    let customFieldNames: [String]
    let hidesEmpty: Bool

    /// Null enabled keys mean that the account never chose: Meerkat's default.
    init(enabled: [String]?, customFieldNames: [String]?, hidesEmpty: Bool) {
        self.enabled = enabled ?? ContactField.allCases.filter(FieldSettings.default.enabled.contains).map(\.rawValue)
        self.customFieldNames = customFieldNames ?? []
        self.hidesEmpty = hidesEmpty
    }
}

/// The account's field choices from `GET /users/me`.
struct FieldSettings: Hashable, Sendable {
    let enabled: Set<ContactField>
    /// Custom fields are never switched off; this is their display order.
    let customFieldNames: [String]
    /// False: the contact page shows an enabled field with no value as "—".
    let hidesEmpty: Bool
    /// False on Meerkat after 1.8.0, which has no anniversary field (#150). Then `enabled` never holds it.
    let hasAnniversary: Bool

    /// Meerkat's default for an account that never chose: all but `role` and `work_information`.
    static let `default` = FieldSettings(enabled: Set(ContactField.allCases).subtracting([.role, .workInformation]),
                                         customFieldNames: [])

    init(enabled: Set<ContactField>, customFieldNames: [String], hidesEmpty: Bool = false, hasAnniversary: Bool = true) {
        self.enabled = hasAnniversary ? enabled : enabled.subtracting([.anniversary])
        self.customFieldNames = customFieldNames
        self.hidesEmpty = hidesEmpty
        self.hasAnniversary = hasAnniversary
    }

    /// Keys Moor Cat doesn't know are dropped, as the web UI does.
    init(_ stored: StoredFieldSettings, hasAnniversary: Bool = true) {
        self.init(enabled: Set(stored.enabled.compactMap(ContactField.init(rawValue:))),
                  customFieldNames: stored.customFieldNames, hidesEmpty: stored.hidesEmpty,
                  hasAnniversary: hasAnniversary)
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
    func replacing(enabled: Set<ContactField>? = nil, customFieldNames: [String]? = nil, hidesEmpty: Bool? = nil) -> FieldSettings {
        FieldSettings(enabled: enabled ?? self.enabled, customFieldNames: customFieldNames ?? self.customFieldNames,
                      hidesEmpty: hidesEmpty ?? self.hidesEmpty, hasAnniversary: hasAnniversary)
    }

    /// These settings with one of the three as the server now holds it.
    func replacing(_ value: FieldSettingValue) -> FieldSettings {
        switch value {
        case .enabled(let keys): replacing(enabled: Set(keys.compactMap(ContactField.init(rawValue:))))
        case .customFieldNames(let names): replacing(customFieldNames: names)
        case .hidesEmpty(let hidesEmpty): replacing(hidesEmpty: hidesEmpty)
        }
    }

    /// The group's fields that this server has, in Meerkat's order.
    func fields(in group: DetailGroup) -> [ContactField] {
        ContactField.allCases.filter { $0.group == group && ($0 != .anniversary || hasAnniversary) }
    }
}

/// One of the three settings, whole: what each of Meerkat's three PATCH endpoints replaces.
enum FieldSettingValue: Hashable, Sendable {
    case enabled([String])
    case customFieldNames([String])
    case hidesEmpty(Bool)
}

extension StoredFieldSettings {
    func holds(_ value: FieldSettingValue) -> Bool {
        switch value {
        case .enabled(let keys): keys == enabled
        case .customFieldNames(let names): names == customFieldNames
        case .hidesEmpty(let hidesEmpty): hidesEmpty == self.hidesEmpty
        }
    }
}

/// One change to the field settings (ADR-0021). Applying a change twice gives what applying it once
/// does, so a change whose reply was lost can be sent again.
enum FieldSettingsChange: Hashable, Sendable {
    case field(ContactField, on: Bool)
    case hidesEmpty(Bool)
    case customFields(CustomFieldsChange)

    /// What the screens show once the change is made.
    func applied(to settings: FieldSettings) -> FieldSettings {
        switch self {
        case .field(let field, on: true): settings.replacing(enabled: settings.enabled.union([field]))
        case .field(let field, on: false): settings.replacing(enabled: settings.enabled.subtracting([field]))
        case .hidesEmpty(let hidesEmpty): settings.replacing(hidesEmpty: hidesEmpty)
        case .customFields(let change): settings.replacing(customFieldNames: change.applied(to: settings.customFieldNames))
        }
    }

    /// What to send. Keys that Moor Cat doesn't know stay in their places.
    func applied(to stored: StoredFieldSettings) -> FieldSettingValue {
        switch self {
        case .field(let field, on: true):
            .enabled(stored.enabled.contains(field.rawValue) ? stored.enabled : stored.enabled + [field.rawValue])
        case .field(let field, on: false): .enabled(stored.enabled.filter { $0 != field.rawValue })
        case .hidesEmpty(let hidesEmpty): .hidesEmpty(hidesEmpty)
        case .customFields(let change): .customFieldNames(change.applied(to: stored.customFieldNames))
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
            + " for this field. Meerkat keeps the values under the name “\(name)”, but no screen shows them."
            + " They show again if a custom field has that name again."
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
    var gender = ""
    var anniversary: PartialDate?
    var isDeceased = false
    var deceasedDate: PartialDate?
    var howWeMet = ""
    var foodPreference = ""
    var contactInformation = ""
    var customFields: [String: String] = [:]
    var employment = EmploymentHistory.empty
    var notes = ContactNotes.empty
    var reminders = ContactReminders.empty
}

/// Meerkat's label for one of its gender values; a value it doesn't know shows as it is.
func genderLabel(_ gender: String) -> String {
    genderLabels[gender] ?? gender
}

private let genderLabels = [
    "male": "Male", "female": "Female", "other": "Other", "prefer_not_to_say": "Prefer not to say",
]
