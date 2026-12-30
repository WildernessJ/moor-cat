import Foundation

/// Where a new contact goes: nowhere but the account.
struct NoParent: Hashable, Sendable {}

/// Every contact field the editor sets. Organization, department, job title and role are left out:
/// they mirror the current job, a blank one on a PUT keeps the stored value, and clearing goes
/// through the employment endpoints (#82). The body keeps them as the server sent them.
struct ContactDraft: Equatable, Sendable {
    var firstName = ""
    var lastName = ""
    var nickname = ""
    var prefix = ""
    var middleName = ""
    var suffix = ""
    /// Meerkat's raw value: "", one of `builtInGenders`, or from Meerkat 2.0 any text.
    var gender = ""
    var pronouns = ""
    var birthday: PartialDate?
    var anniversary: PartialDate?
    var isDeceased = false
    /// A full date: Meerkat refuses `--MM-DD` here.
    var deceasedDate: PartialDate?
    var emails: [LabeledValue] = []
    var phones: [LabeledValue] = []
    var addresses: [PostalAddress] = []
    var urls: [LabeledValue] = []
    var impps: [LabeledValue] = []
    var workInformation = ""
    var howWeMet = ""
    var foodPreference = ""
    var contactInformation = ""
    var note = ""
    /// The whole map, names the account no longer lists included, so a save keeps them. An empty
    /// value is the same as none, so the map holds none.
    var customFields: [String: String] = [:]
    /// In Meerkat's order.
    var circles: [String] = []
}

enum ContactResource: EditableResource {
    static let replyKey = "contact"
    /// What `GET /contacts/:id` preloads, and the photo, which has its own endpoints. A PUT reply
    /// carries none of the preloads, and the list adds the thumbnail.
    static let expansionKeys: Set<String> = [
        "relationships", "notes", "activities", "reminders", "employment_histories", "photo", "photo_thumbnail",
    ]

    /// Meerkat 1.8.0 web UI's label choices for emails, phones, addresses and websites. A messaging
    /// service's label is free text there and here.
    static let standardLabels = ["home", "work", "cell", "fax", "other"]

    static func locate(_ id: ContactID) -> Locator { .record("contacts/\(id.rawValue)") }

    static func key(of value: Person) -> ContactID { value.id }

    static func createPath(in _: NoParent) -> String { "contacts" }

    /// Newest first, one page of Meerkat's default 25: a new contact has the highest id, so the
    /// page holds it unless 25 more were made since. Every draft key is on the list's default fields.
    static func list(for _: ContactDraft, in _: NoParent) -> Locator.List {
        Locator.List(path: "contacts", itemsKey: "contacts", paged: false,
                     query: [URLQueryItem(name: "sort", value: "id"), URLQueryItem(name: "order", value: "desc")])
    }

    static func knownKeys(in _: NoParent, of snapshot: Snapshot) -> Set<ContactID> {
        Set(snapshot.directory.contactIDs)
    }

    static func parse(_ record: JSONObject) -> Person? { Person(record: record) }

    static func draft(of person: Person) -> ContactDraft {
        let details = person.details
        return ContactDraft(
            firstName: person.firstName, lastName: person.lastName, nickname: person.nickname,
            prefix: details.prefix, middleName: details.middleName, suffix: details.suffix, gender: details.gender,
            pronouns: details.pronouns, birthday: person.birthday, anniversary: details.anniversary, isDeceased: details.isDeceased,
            deceasedDate: details.deceasedDate, emails: details.emails, phones: details.phones,
            addresses: details.addresses, urls: details.urls, impps: details.impps,
            workInformation: details.workInformation, howWeMet: details.howWeMet,
            foodPreference: details.foodPreference, contactInformation: details.contactInformation,
            note: details.note, customFields: details.customFields.filter { !$0.value.isEmpty }, circles: person.circles
        )
    }

    static func newDraft(today _: Date) -> ContactDraft { ContactDraft() }

    /// Rows the user added and left blank are not sent. Meerkat would refuse a blank email,
    /// phone, website or handle, and keep a blank address. Meerkat 2.0 trims the gender and the
    /// pronouns itself.
    static func normalized(_ draft: ContactDraft) -> ContactDraft {
        func filled(_ items: [LabeledValue]) -> [LabeledValue] { items.filter { !isBlank($0.value) } }
        var draft = draft
        draft.gender = genderValue(typed: draft.gender.trimmingCharacters(in: .whitespacesAndNewlines))
        draft.pronouns = draft.pronouns.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.emails = filled(draft.emails)
        draft.phones = filled(draft.phones)
        draft.urls = filled(draft.urls)
        draft.impps = filled(draft.impps)
        draft.addresses = draft.addresses.filter { address in
            ![address.street, address.city, address.region, address.postal, address.country].allSatisfy(isBlank)
        }
        return draft
    }

    /// The keys whose wire value changed. Meerkat sets `email`, `phone` and `address` from the
    /// first entry of their list only when the list has one, so a changed list also sends its
    /// legacy key empty: the server refills it, or it stays empty with the list.
    static func edits(_ draft: ContactDraft, from base: ContactDraft) -> JSONObject {
        let old = wire(base)
        var edits = wire(draft).filter { old[$0.key] != $0.value }
        for (list, legacy) in legacyCopies where edits[list] != nil { edits[legacy] = .string("") }
        return edits
    }

    static func newRecord(_ draft: ContactDraft, in _: NoParent) -> JSONObject { wire(draft) }

    /// Meerkat's other limits and formats show through its 400.
    static func problems(_ draft: ContactDraft) -> [String] {
        isBlank(draft.firstName) ? ["Give the contact a first name."] : []
    }

    /// A contact the directory holds takes the reply's contact fields and keeps what the reply
    /// lacks or a contact write doesn't change: its notes, reminders, jobs, life events, photo,
    /// thumbnail and archived flag. Its relationship rows and activities live outside `Person` and stay. A
    /// deleted contact leaves as `Snapshot.removingPerson` says. The journal holds only notes with
    /// no contact, so it never changes.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<Person>) -> Snapshot? {
        let reply: Person
        switch change {
        case .saved(let saved): reply = saved
        case .deleted(let person): return snapshot.removingPerson(person.id)
        }
        guard let held = snapshot.directory.person(reply.id) else {
            return snapshot.replacing(directory: snapshot.directory.upserting(reply))
        }
        var details = reply.details
        details.employment = held.details.employment
        details.notes = held.details.notes
        details.reminders = held.details.reminders
        details.lifeEvents = held.details.lifeEvents
        let merged = Person(id: reply.id, firstName: reply.firstName, lastName: reply.lastName, nickname: reply.nickname,
                            birthday: reply.birthday, isArchived: held.isArchived, thumbnail: held.thumbnail,
                            photo: held.photo, details: details, circles: reply.circles)
        return snapshot.replacing(directory: snapshot.directory.upserting(merged))
    }

    /// The question before Delete Contact, from what the release's delete removes and keeps.
    static func deleteConfirmation(name: String, on release: MeerkatRelease) -> (title: String, message: String) {
        let message = switch release {
        case .v1:
            "Meerkat also deletes the notes, reminders, jobs and relationships of \(name). "
                + "Activities stay, without \(name). Other contacts keep their relationships to \(name), unlinked. "
                + "This can't be undone."
        case .v2:
            "Meerkat moves the contact to its trash, with its notes, reminders, jobs, relationships, life events and "
                + "gifts. Activities stay, without the contact, and so do gifts shared with others. "
                + "The relationships of other contacts are unlinked, and a restore does not link them again. You can restore the contact from Trash in Settings until "
                + "Meerkat deletes it for good."
        }
        return ("Delete \(name)?", message)
    }

    /// The question before Archive Contact, with what Meerkat's web app says it deletes.
    static func archiveConfirmation(name: String) -> (title: String, message: String) {
        ("Archive \(name)?",
         "Meerkat deletes all reminders of \(name). You can unarchive \(name) later, but the reminders won't be restored.")
    }

    /// The label choices for one row: the standard ones, and the row's own when it is another.
    static func labelChoices(keeping label: String) -> [String] {
        standardLabels.contains(label) ? standardLabels : standardLabels + [label]
    }

    /// The circle a typed name adds: an existing one when only case or surrounding spaces differ,
    /// as Meerkat counts those as duplicates, else the trimmed name. Nil for a blank name.
    static func circle(named input: String, among circles: [String]) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return circles.first { $0.trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() } ?? name
    }

    private static let legacyCopies = ["emails": "email", "phones": "phone", "addresses": "address"]

    /// Every key the draft sets, in Meerkat's `ContactInput` form. Each release ignores the keys it
    /// doesn't know, such as `note` on 1.8.0.
    private static func wire(_ draft: ContactDraft) -> JSONObject {
        func date(_ date: PartialDate?) -> JSONValue { .string(date?.meerkatString ?? "") }
        func values(_ items: [LabeledValue]) -> JSONValue {
            .array(items.map { .object(["type": .string($0.label), "value": .string($0.value)]) })
        }
        return [
            "firstname": .string(draft.firstName), "lastname": .string(draft.lastName),
            "nickname": .string(draft.nickname), "prefix": .string(draft.prefix),
            "middle_name": .string(draft.middleName), "suffix": .string(draft.suffix), "gender": .string(draft.gender),
            "pronouns": .string(draft.pronouns), "birthday": date(draft.birthday), "anniversary": date(draft.anniversary),
            "is_deceased": .bool(draft.isDeceased), "deceased_date": date(draft.deceasedDate),
            "emails": values(draft.emails), "phones": values(draft.phones), "urls": values(draft.urls),
            "impps": values(draft.impps),
            "addresses": .array(draft.addresses.map { address in
                .object(["type": .string(address.label), "street": .string(address.street),
                         "city": .string(address.city), "region": .string(address.region),
                         "postal": .string(address.postal), "country": .string(address.country)])
            }),
            "work_information": .string(draft.workInformation), "how_we_met": .string(draft.howWeMet),
            "food_preference": .string(draft.foodPreference), "contact_information": .string(draft.contactInformation),
            "note": .string(draft.note),
            "custom_fields": .object(draft.customFields.mapValues(JSONValue.string)),
            "circles": .array(draft.circles.map(JSONValue.string)),
        ]
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
