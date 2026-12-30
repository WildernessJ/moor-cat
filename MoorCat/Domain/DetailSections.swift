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
    /// A field with no value. A flag, because a contact can hold "—" as a value.
    var isEmpty = false

    static func empty(_ label: String) -> DetailRow { DetailRow(label: label, value: "—", action: nil, isEmpty: true) }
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
    case map(String, MapsApp)
    case open(String)

    /// Nil when the value can't make a safe link: a phone with no digits, a website that isn't
    /// http or https.
    var url: URL? {
        switch self {
        case .call(let number):
            return Self.phoneURL("tel", number, keeping: "+*#")
        case .mail(let address):
            return Self.mailURL("mailto", address)
        case .map(let oneLine, let app):
            return app.url(for: oneLine)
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
        // No FaceTime for email: iOS shows its Call prompt, then starts no call (#44).
        case .mail, .map, .open:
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
/// fields show: a field shows when the account enables it, and one that holds only whitespace shows
/// as "—", or not at all when the account hides empty fields.
/// `maps` has no default, so a caller can't ignore the chosen app by leaving it out. A group in
/// `editable` shows even when it is empty, so the page has a place for its Add button. The jobs never
/// show when the account hides them.
func detailSections(for person: Person, settings: FieldSettings, maps: MapsApp,
                    editable: Set<DetailGroup> = []) -> [DetailSection] {
    func orEmpty(_ rows: [DetailRow], _ label: String) -> [DetailRow] {
        rows.isEmpty && !settings.hidesEmpty ? [.empty(label)] : rows
    }
    var groups: [DetailGroup] = [.communication, .name, .work, .employment, .personal, .about]
    if settings.hiddenTabs.contains(.employmentHistory) { groups.removeAll { $0 == .employment } }
    var sections = groups.map { group in
        let fieldRows = ContactField.allCases
            .filter { $0.group == group && settings.enabled.contains($0) }
            .flatMap { field in
                let own = rows(for: field, of: person, maps: maps).map { orEmpty($0, field.label) } ?? []
                // Meerkat has no setting for the pronouns: they follow the gender's.
                guard field == .gender, settings.release == .v2 else { return own }
                return own + orEmpty(textRow("Pronouns", person.details.pronouns), "Pronouns")
            }
        let extra: [DetailRow] = switch group {
        case .name: fullNameRow(person, settings: settings)
        case .employment: person.details.employment.jobs.map(jobRow)
        default: []
        }
        return DetailSection(group: group, title: group.title, rows: extra + fieldRows)
    }
    let custom = settings.customFieldNames.flatMap { name in
        orEmpty(textRow(name, person.details.customFields[name] ?? ""), name)
    }
    sections.append(DetailSection(group: .custom, title: DetailGroup.custom.title, rows: custom))
    return sections.filter { !$0.rows.isEmpty || editable.contains($0.group) }
}

/// A note as both contact page layouts show it, with the note, so a tap can open it.
struct NoteRow: Identifiable, Hashable, Sendable {
    let note: Note
    /// The note's day as the label, the trimmed content as the value.
    let row: DetailRow

    var id: UInt { note.id }
}

/// Newest first. A note that holds only whitespace gets no row.
func noteRows(_ notes: ContactNotes) -> [NoteRow] {
    notes.notes.compactMap { note in textRow(note.date.formattedMeerkatDay, note.content).first.map { NoteRow(note: note, row: $0) } }
}

/// The contact's circles as one line for the page header, in Meerkat's order; nil when there are
/// none. Meerkat's web UI shows circles in the header whatever the field settings, and no field
/// setting names them.
func headerCircles(for person: Person) -> String? {
    let names = person.circles.map(trimmed).filter { !$0.isEmpty }
    return names.isEmpty ? nil : names.joined(separator: ", ")
}

/// A reminder as the contact page and the reminders list show it.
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

extension ReminderRow {
    init(_ reminder: Reminder, today: CalendarDay) {
        self.init(id: reminder.id, message: trimmed(reminder.message), day: reminder.remindAt.formattedMeerkatDay,
                  recurrence: reminder.recurrence == .once ? nil : reminder.recurrence.label,
                  isOverdue: reminder.isOverdue(on: today), byMail: reminder.byMail,
                  isFlexible: reminder.reoccursFromCompletion && reminder.recurrence != .once)
    }
}

/// The contact's reminders, soonest first; none means no Reminders section.
func reminderRows(for person: Person, today: CalendarDay) -> [ReminderRow] {
    person.details.reminders.reminders.map { ReminderRow($0, today: today) }
}

/// A gift as the contact page shows it.
struct GiftRow: Identifiable, Hashable, Sendable {
    let id: UInt
    let title: String
    /// The status, then the date if there is one.
    let caption: String
    /// The notes, then the text of a link that can't make a safe one, so it still shows.
    let description: String
    /// Names the other people of a shared gift.
    let others: String?
    /// Nil when the gift's link can't make a safe one.
    let link: URL?
}

extension GiftRow {
    init(_ entry: GiftEntry) {
        let gift = entry.gift
        let link = DetailAction.open(trimmed(gift.url)).url
        let names = entry.people.map(\.displayName).joined(separator: ", ")
        self.init(id: gift.id, title: trimmed(gift.title),
                  caption: [gift.status.label, gift.date?.formatted()].compactMap(\.self).joined(separator: " · "),
                  description: [gift.description, link == nil ? gift.url : ""].map(trimmed).filter { !$0.isEmpty }
                      .joined(separator: "\n"),
                  others: names.isEmpty ? nil : "Also \(gift.status == .received ? "from" : "for") \(names)",
                  link: link)
    }
}

/// None when the account hides the gifts.
func giftRows(for page: ContactPage, settings: FieldSettings) -> [GiftRow] {
    settings.hiddenTabs.contains(.gifts) ? [] : page.gifts.map(GiftRow.init)
}

/// The completed reminders the contact page lists before Show All: the newest five, so a weekly
/// reminder's history can't push the notes and activities far down.
func listedCompletions(_ completions: [ReminderCompletion], showsAll: Bool) -> [ReminderCompletion] {
    showsAll ? completions : Array(completions.prefix(5))
}

/// Empty when the field holds nothing, nil when the page shows its value in another place.
private func rows(for field: ContactField, of person: Person, maps: MapsApp) -> [DetailRow]? {
    let details = person.details
    func inFullName(_ part: String) -> [DetailRow]? { trimmed(part).isEmpty ? [] : nil }
    switch field {
    case .emails: return details.emails.flatMap { typedRow($0, fallback: field.label, action: DetailAction.mail) }
    case .phones: return details.phones.flatMap { typedRow($0, fallback: field.label, action: DetailAction.call) }
    case .addresses: return details.addresses.flatMap { addressRow($0, maps: maps) }
    case .urls: return details.urls.flatMap { typedRow($0, fallback: "Website", action: DetailAction.open) }
    case .impps: return details.impps.flatMap { typedRow($0, fallback: field.label, action: nil) }
    case .prefix: return inFullName(details.prefix)
    case .middleName: return inFullName(details.middleName)
    case .suffix: return inFullName(details.suffix)
    case .nickname: return textRow(field.label, person.nickname)
    case .organization: return textRow(field.label, details.organization)
    case .department: return textRow(field.label, details.department)
    case .jobTitle: return textRow(field.label, details.jobTitle)
    case .role: return textRow(field.label, details.role)
    case .workInformation: return textRow(field.label, details.workInformation)
    case .gender: return textRow(field.label, genderLabel(details.gender))
    case .birthday: return person.birthday == nil ? [] : nil // The header shows it.
    case .anniversary: return textRow(field.label, details.anniversary?.formattedDate() ?? "")
    case .isDeceased:
        guard details.isDeceased else { return [] }
        return textRow(field.label, details.deceasedDate?.formattedDate() ?? "Yes")
    case .howWeMet: return textRow(field.label, details.howWeMet)
    case .foodPreference: return textRow(field.label, details.foodPreference)
    case .contactInformation: return textRow(field.label, details.contactInformation)
    case .note: return textRow(field.label, details.note)
    }
}

/// Shown only when it says more than the display name: a prefix, middle name or suffix.
private func fullNameRow(_ person: Person, settings: FieldSettings) -> [DetailRow] {
    let details = person.details
    func part(_ field: ContactField, _ value: String) -> String { settings.enabled.contains(field) ? value : "" }
    let parts = [part(.prefix, details.prefix), person.firstName, part(.middleName, details.middleName),
                 person.lastName, part(.suffix, details.suffix)]
    let fullName = parts.map(trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    guard fullName != person.firstLastName else { return [] }
    return textRow("Full Name", fullName)
}

func jobRow(_ job: Job) -> DetailRow {
    var details = [job.jobTitle, job.department, job.role].map(trimmed).filter { !$0.isEmpty }
    let organization = trimmed(job.organization)
    let title = organization.isEmpty ? (details.isEmpty ? "Job" : details.removeFirst()) : organization
    let lines = [title, details.joined(separator: " · "), trimmed(job.notes)].filter { !$0.isEmpty }
    return DetailRow(label: job.dateRange, value: lines.joined(separator: "\n"), action: nil)
}

/// The date as the label, the type and then the note as the value.
func lifeEventRow(_ event: LifeEvent) -> DetailRow {
    DetailRow(label: event.date?.formattedDate() ?? "Unknown Date",
              value: [event.type, event.note].map(trimmed).filter { !$0.isEmpty }.joined(separator: "\n"), action: nil)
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

private func addressRow(_ address: PostalAddress, maps: MapsApp) -> [DetailRow] {
    let cityLine = [address.city, address.region, address.postal].map(trimmed).filter { !$0.isEmpty }
    let lines = [trimmed(address.street), cityLine.joined(separator: " "), trimmed(address.country)]
        .filter { !$0.isEmpty }
    let oneLine = [address.street, address.city, address.region, address.postal, address.country]
        .map(trimmed).filter { !$0.isEmpty }.joined(separator: ", ")
    return textRow(typeLabel(address.label, fallback: ContactField.addresses.label), lines.joined(separator: "\n"),
                   action: .map(oneLine, maps))
}

private func typeLabel(_ type: String, fallback: String) -> String {
    let type = trimmed(type)
    return type.isEmpty ? fallback : type.capitalized
}

private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
