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
