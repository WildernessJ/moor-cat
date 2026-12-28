import Foundation

/// A relationship row's id with its owner, whose list is the row's only GET.
struct RelationshipKey: Hashable, Sendable {
    let owner: ContactID
    let id: UInt
}

/// Every field a user sets on a Meerkat relationship, as flat as Meerkat's `RelationshipInput`. A
/// linked row keeps its own name, gender and birthday, so they stay in the draft and go back as
/// they were unless the user changes them.
struct RelationshipDraft: Equatable, Sendable {
    /// Meerkat's free-text `type`, read from the owner's side.
    var label: String
    var linked: ContactID?
    var name: String
    /// Meerkat's raw value: "", male, female, other or prefer_not_to_say.
    var gender: String
    var birthday: PartialDate?
    /// `.ended(nil)` only when the opened row's end is no date. It is never sent.
    var period: Period

    /// What Meerkat's web UI stores for a linked person: the contact's name, and no gender or
    /// birthday, which the page reads from the contact. The dates are the relationship's own and stay.
    /// Unlinking later keeps the name to edit.
    mutating func link(to person: Person) {
        linked = person.id
        // The web UI's `contactDisplayName`: first and last name, no nickname.
        name = person.sortName
        gender = ""
        birthday = nil
    }

    /// The new-contact form's start for this person: the typed name, gender and birthday, which
    /// `link(to:)` then clears here. As the web UI does, the first word is the first name. Blank
    /// for a linked draft, whose name is the other contact's.
    var newContact: ContactDraft {
        guard linked == nil else { return ContactDraft() }
        let words = name.split(whereSeparator: \.isWhitespace)
        return ContactDraft(firstName: words.first.map(String.init) ?? "",
                            lastName: words.dropFirst().joined(separator: " "), gender: gender, birthday: birthday)
    }
}

enum RelationshipResource: EditableResource {
    /// Meerkat's validator limits, counted in runes (Unicode scalars).
    static let labelLimit = 50
    static let nameLimit = 100

    /// Meerkat's web UI choices for `type`, in its order. Any other text is allowed too.
    static let presets = [
        "Child", "Parent", "Mother", "Father", "Spouse", "Partner", "Sibling", "Brother", "Sister", "Friend",
        "Best Friend", "Colleague", "Manager", "Employee", "Neighbor", "Other",
    ]

    static let replyKey = "relationship"
    /// The linked contact's record, whose name and birthday change with the contact.
    static let expansionKeys: Set<String> = ["related_contact"]

    static func locate(_ key: RelationshipKey) -> Locator {
        .listed("contacts/\(key.owner.rawValue)/relationships/\(key.id)", in: ownersList(key.owner))
    }

    static func key(of value: RelationshipRow) -> RelationshipKey { RelationshipKey(owner: value.owner, id: value.id) }

    static func createPath(in owner: ContactID) -> String { "contacts/\(owner.rawValue)/relationships" }

    static func list(for _: RelationshipDraft, in owner: ContactID) -> Locator.List { ownersList(owner) }

    static func knownKeys(in owner: ContactID, of snapshot: Snapshot) -> Set<RelationshipKey> {
        Set(snapshot.directory.rows.filter { $0.owner == owner }.map(key(of:)))
    }

    /// A birthday that isn't a real date reads as none, as on the contact page. Saving never
    /// clears it by accident: `edits` leaves an untouched birthday out, so the server's own string
    /// goes back. Meerkat 1.8.0 sends no start or end date.
    static func parse(_ record: JSONObject) -> RelationshipRow? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .integer(let owner)? = record["contact_id"], owner > 0,
              case .string(let name)? = record["name"],
              case .string(let label)? = record["type"],
              case .string(let gender)? = record["gender"],
              case .string(let birthday)? = record["birthday"]
        else { return nil }
        let linked: ContactID?
        switch record["related_contact_id"] ?? .null {
        case .null, .integer(0): linked = nil
        case .integer(let id) where id > 0: linked = ContactID(rawValue: UInt(id))
        default: return nil
        }
        func date(_ key: String) -> String { if case .string(let date)? = record[key] { date } else { "" } }
        return RelationshipRow(id: UInt(id), owner: ContactID(rawValue: UInt(owner)), label: label, linked: linked,
                               name: name, birthday: PartialDate(meerkat: birthday), gender: gender,
                               period: Period(meerkatStart: date("start_date"), end: date("end_date")))
    }

    static func draft(of value: RelationshipRow) -> RelationshipDraft {
        RelationshipDraft(label: value.label, linked: value.linked, name: value.name, gender: value.gender,
                          birthday: value.birthday, period: value.period)
    }

    static func newDraft(today _: Date) -> RelationshipDraft {
        RelationshipDraft(label: "", linked: nil, name: "", gender: "", birthday: nil, period: .undated)
    }

    static func edits(_ draft: RelationshipDraft, from base: RelationshipDraft) -> JSONObject {
        let old = wire(base)
        return wire(draft).filter { old[$0.key] != $0.value }
    }

    /// Dates that are not set are left out: Meerkat 1.8.0 has no keys for them.
    static func newRecord(_ draft: RelationshipDraft, in _: ContactID) -> JSONObject {
        wire(draft).filter { !["start_date", "end_date"].contains($0.key) || $0.value != .string("") }
    }

    /// In form order, top to bottom. Meerkat's rule for a future end shows through its 400; the
    /// pickers don't offer one.
    static func problems(_ draft: RelationshipDraft) -> [String] {
        var problems: [String] = []
        if isBlank(draft.label) { problems.append("Choose or type a relationship.") }
        if draft.label.unicodeScalars.count > labelLimit {
            problems.append("A relationship can hold up to \(labelLimit.formatted()) characters.")
        }
        if isBlank(draft.name) { problems.append("Give the person a name.") }
        if draft.name.unicodeScalars.count > nameLimit {
            problems.append("A name can hold up to \(nameLimit.formatted()) characters.")
        }
        if draft.period.endsBeforeItStarts { problems.append("A relationship can’t end before it starts.") }
        return problems
    }

    /// Never nil: a save is an upsert by id, and rebuilding the directory moves the incoming tie
    /// to the linked contact's page.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<RelationshipRow>) -> Snapshot? {
        switch change {
        case .saved(let row): snapshot.replacing(directory: snapshot.directory.upserting(row))
        case .deleted(let row): snapshot.replacing(directory: snapshot.directory.removingRow(row.id))
        }
    }

    private static func ownersList(_ owner: ContactID) -> Locator.List {
        Locator.List(path: "contacts/\(owner.rawValue)/relationships", itemsKey: "relationships", paged: false)
    }

    /// Every key of Meerkat's `RelationshipInput` the draft can say. An end that is no date is left
    /// out, so it never goes as "", which would take the end away.
    private static func wire(_ draft: RelationshipDraft) -> JSONObject {
        var wire: JSONObject = [
            "type": .string(draft.label), "name": .string(draft.name), "gender": .string(draft.gender),
            "birthday": .string(draft.birthday?.meerkatString ?? ""),
            "related_contact_id": draft.linked.map { .integer(Int64($0.rawValue)) } ?? .null,
            "start_date": .string(draft.period.start?.meerkatString ?? ""),
        ]
        switch draft.period.end {
        case .current: wire["end_date"] = .string("")
        case .ended(let end?): wire["end_date"] = .string(end.meerkatString)
        case .ended(nil): break
        }
        return wire
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
