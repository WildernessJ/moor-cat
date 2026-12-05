import Foundation

struct DetailSection: Hashable, Sendable {
    let group: DetailGroup
    let title: String
    let rows: [DetailRow]
}

struct DetailRow: Hashable, Sendable {
    let label: String
    let value: String
    let action: DetailAction?
}

struct MenuLink: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case message, faceTime
    }

    let kind: Kind
    let url: URL
}

enum DetailAction: Hashable, Sendable {
    case call(String)
    case mail(String)
    case map(String)
    case open(String)

    /// Nil when the value can't make a safe link: a phone with no digits, a website that isn't
    /// http or https.
    var url: URL? {
        switch self {
        case .call(let number):
            return Self.phoneURL("tel", number, keeping: "+*#")
        case .mail(let address):
            return Self.mailURL("mailto", address)
        case .map(let oneLine):
            guard let query = oneLine.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
            return URL(string: "https://maps.apple.com/?q=\(query)")
        case .open(let website):
            return Self.webURL(website)
        }
    }

    /// The links a row's long-press menu offers beside Copy. Service codes such as `*31#` only
    /// make sense to dial, so Message and FaceTime keep just the digits and `+`.
    var menuLinks: [MenuLink] {
        let links: [(MenuLink.Kind, URL?)] = switch self {
        case .call(let number):
            [(.message, Self.phoneURL("sms", number, keeping: "+")),
             (.faceTime, Self.phoneURL("facetime", number, keeping: "+"))]
        case .mail(let address):
            [(.faceTime, Self.faceTimeURL(address))]
        case .map, .open:
            []
        }
        return links.compactMap { kind, url in url.map { MenuLink(kind: kind, url: $0) } }
    }

    private static func phoneURL(_ scheme: String, _ number: String, keeping symbols: String) -> URL? {
        let dialable = number.filter { $0.isASCII && ($0.isNumber || symbols.contains($0)) }
        guard dialable.contains(where: \.isNumber) else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.path = dialable
        return parts.url
    }

    private static func mailURL(_ scheme: String, _ address: String) -> URL? {
        guard address.contains("@") else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.path = address
        return parts.url
    }

    /// Apple's FaceTime link reference gives `facetime:user@example.com` for web pages and
    /// `facetime://user@example.com` for apps. From an app, the web form shows iOS's call prompt and
    /// then starts no call to an email address (#44).
    private static func faceTimeURL(_ address: String) -> URL? {
        guard address.contains("@"),
              let encoded = address.addingPercentEncoding(withAllowedCharacters: unreserved.union(["@", "+"]))
        else { return nil }
        return URL(string: "facetime://" + encoded)
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func webURL(_ text: String) -> URL? {
        // `mailto:x`, `javascript:x`: another scheme, not a bare host. `host:8080` is a bare host.
        let otherScheme = /^[A-Za-z][A-Za-z0-9+.\-]*:(?![0-9])/
        let candidate: String
        if text.contains(where: \.isWhitespace) {
            return nil
        } else if text.contains("://") {
            candidate = text
        } else if text.firstMatch(of: otherScheme) != nil {
            return nil
        } else {
            candidate = "https://" + text
        }
        guard let parts = URLComponents(string: candidate),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty
        else { return nil }
        return parts.url
    }
}

/// What the contact page shows below its header, in order. The only place that decides which
/// fields show: a field shows when the account enables it and it holds more than whitespace.
func detailSections(for person: Person, settings: FieldSettings) -> [DetailSection] {
    let groups: [(DetailGroup, String)] = [
        (.communication, "Communication"), (.name, "Name"), (.work, "Work"),
        (.employment, "Employment History"), (.personal, "Personal"), (.about, "About"),
    ]
    var sections = groups.map { group, title in
        let fieldRows = ContactField.allCases
            .filter { $0.group == group && settings.enabled.contains($0) }
            .flatMap { rows(for: $0, of: person) }
        let extra: [DetailRow] = switch group {
        case .name: fullNameRow(person, settings: settings)
        case .employment: person.details.employment.jobs.map(jobRow)
        default: []
        }
        return DetailSection(group: group, title: title, rows: extra + fieldRows)
    }
    let custom = settings.customFieldNames.flatMap { name in
        textRow(name, person.details.customFields[name] ?? "")
    }
    sections.append(DetailSection(group: .custom, title: "Custom Fields", rows: custom))
    let notes = person.details.notes.notes.flatMap { textRow($0.date.formattedMeerkatDay, $0.content) }
    sections.append(DetailSection(group: .notes, title: "Notes", rows: notes))
    return sections.filter { !$0.rows.isEmpty }
}

/// A reminder as the contact page shows it.
struct ReminderRow: Identifiable, Hashable, Sendable {
    let id: UInt
    let message: String
    let day: String
    /// Nil when the reminder doesn't repeat: Meerkat's web UI shows no recurrence for `once`.
    let recurrence: String?
    let isOverdue: Bool
    let byMail: Bool
    /// Meerkat's web UI shows "Flexible" only on a reminder that repeats.
    let isFlexible: Bool
}

/// The contact's reminders, soonest first; none means no Reminders section. `now` and `timeZone`
/// decide which are overdue.
func reminderRows(for person: Person, now: Date, timeZone: TimeZone) -> [ReminderRow] {
    person.details.reminders.reminders.map { reminder in
        ReminderRow(id: reminder.id, message: trimmed(reminder.message), day: reminder.remindAt.formattedMeerkatDay,
                    recurrence: reminder.recurrence == .once ? nil : reminder.recurrence.label,
                    isOverdue: reminder.isOverdue(now: now, timeZone: timeZone), byMail: reminder.byMail,
                    isFlexible: reminder.reoccursFromCompletion && reminder.recurrence != .once)
    }
}

private func rows(for field: ContactField, of person: Person) -> [DetailRow] {
    let details = person.details
    switch field {
    case .emails: return details.emails.flatMap { typedRow($0, fallback: "Email", action: DetailAction.mail) }
    case .phones: return details.phones.flatMap { typedRow($0, fallback: "Phone", action: DetailAction.call) }
    case .addresses: return details.addresses.flatMap(addressRow)
    case .urls: return details.urls.flatMap { typedRow($0, fallback: "Website", action: DetailAction.open) }
    case .impps: return details.impps.flatMap { typedRow($0, fallback: "Messaging", action: nil) }
    case .prefix, .middleName, .suffix: return [] // Parts of the Full Name row.
    case .nickname: return textRow("Nickname", person.nickname)
    case .organization: return textRow("Organization", details.organization)
    case .department: return textRow("Department", details.department)
    case .jobTitle: return textRow("Job Title", details.jobTitle)
    case .role: return textRow("Role", details.role)
    case .workInformation: return textRow("Work Information", details.workInformation)
    case .gender: return textRow("Gender", genderLabels[details.gender] ?? details.gender)
    case .birthday: return [] // The header shows it.
    case .anniversary: return textRow("Anniversary", details.anniversary?.formattedDate() ?? "")
    case .isDeceased:
        guard details.isDeceased else { return [] }
        return textRow("Deceased", details.deceasedDate?.formattedDate() ?? "Yes")
    case .howWeMet: return textRow("How We Met", details.howWeMet)
    case .foodPreference: return textRow("Food Preferences", details.foodPreference)
    case .contactInformation: return textRow("Additional Contact Information", details.contactInformation)
    }
}

private let genderLabels = [
    "male": "Male", "female": "Female", "other": "Other", "prefer_not_to_say": "Prefer not to say",
]

/// Shown only when it says more than the display name: a prefix, middle name or suffix, or a
/// first name the nickname hides.
private func fullNameRow(_ person: Person, settings: FieldSettings) -> [DetailRow] {
    let details = person.details
    func part(_ field: ContactField, _ value: String) -> String { settings.enabled.contains(field) ? value : "" }
    let parts = [part(.prefix, details.prefix), person.firstName, part(.middleName, details.middleName),
                 person.lastName, part(.suffix, details.suffix)]
    let fullName = parts.map(trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    guard fullName != person.displayName else { return [] }
    return textRow("Full Name", fullName)
}

private func jobRow(_ job: Job) -> DetailRow {
    var details = [job.jobTitle, job.department, job.role].map(trimmed).filter { !$0.isEmpty }
    let organization = trimmed(job.organization)
    let title = organization.isEmpty ? (details.isEmpty ? "Job" : details.removeFirst()) : organization
    let lines = [title, details.joined(separator: " · "), trimmed(job.notes)].filter { !$0.isEmpty }
    return DetailRow(label: job.dateRange, value: lines.joined(separator: "\n"), action: nil)
}

private func textRow(_ label: String, _ value: String, action: DetailAction? = nil) -> [DetailRow] {
    let value = trimmed(value)
    guard !value.isEmpty else { return [] }
    return [DetailRow(label: label, value: value, action: action.flatMap { $0.url == nil ? nil : $0 })]
}

private func typedRow(_ item: LabeledValue, fallback: String, action: ((String) -> DetailAction)?) -> [DetailRow] {
    let value = trimmed(item.value)
    return textRow(typeLabel(item.label, fallback: fallback), value, action: action?(value))
}

private func addressRow(_ address: PostalAddress) -> [DetailRow] {
    let cityLine = [address.city, address.region, address.postal].map(trimmed).filter { !$0.isEmpty }
    let lines = [trimmed(address.street), cityLine.joined(separator: " "), trimmed(address.country)]
        .filter { !$0.isEmpty }
    let oneLine = [address.street, address.city, address.region, address.postal, address.country]
        .map(trimmed).filter { !$0.isEmpty }.joined(separator: ", ")
    return textRow(typeLabel(address.label, fallback: "Address"), lines.joined(separator: "\n"),
                   action: .map(oneLine))
}

private func typeLabel(_ type: String, fallback: String) -> String {
    let type = trimmed(type)
    return type.isEmpty ? fallback : type.capitalized
}

private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
