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
}

enum DetailGroup: Hashable, Sendable {
    case communication, name, work, employment, personal, about, custom
}

/// The account's field choices from `GET /users/me`.
struct FieldSettings: Hashable, Sendable {
    let enabled: Set<ContactField>
    /// Custom fields are never switched off; this is their display order.
    let customFieldNames: [String]

    /// Meerkat's default for an account that never chose: all but `role` and `work_information`.
    static let `default` = FieldSettings(enabled: Set(ContactField.allCases).subtracting([.role, .workInformation]),
                                         customFieldNames: [])

    init(enabled: Set<ContactField>, customFieldNames: [String]) {
        self.enabled = enabled
        self.customFieldNames = customFieldNames
    }

    func without(_ field: ContactField) -> FieldSettings {
        FieldSettings(enabled: enabled.subtracting([field]), customFieldNames: customFieldNames)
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

    /// `nil` enabled keys mean the default; keys Moor Cat doesn't know are dropped, as the web UI does.
    init(meerkatEnabled: [String]?, customFieldNames: [String]?) {
        enabled = meerkatEnabled.map { Set($0.compactMap(ContactField.init(rawValue:))) } ?? Self.default.enabled
        self.customFieldNames = customFieldNames ?? []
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
