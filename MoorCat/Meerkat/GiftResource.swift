import Foundation

/// Every field a user sets on a Meerkat gift.
struct GiftDraft: Equatable, Sendable {
    var title: String
    var description: String
    var url: String
    var status: GiftStatus
    var date: PeriodDate?
    var contacts: Set<ContactID>

    /// The planned day stays when it has come. Any other date becomes today, as in Meerkat's web app.
    mutating func markGiven(today: CalendarDay) {
        status = .given
        if case .day? = date, let date, date.firstDay <= today { return }
        date = .day(year: today.year, month: today.month, day: today.day)
    }
}

/// Only Meerkat 2.0 has gifts. A gift belongs to its contacts, never to one of them, and has at
/// least one: no list holds a gift with none.
enum GiftResource: EditableResource {
    /// Meerkat's validator limits, counted in runes (Unicode scalars).
    static let titleLimit = 200
    static let descriptionLimit = 2000
    static let urlLimit = 2000

    /// Meerkat sends every gift bare.
    static let replyKey = "gift"
    /// The contacts' names, which change with the contact.
    static let expansionKeys: Set<String> = ["contacts"]

    static func locate(_ id: UInt) -> Locator { .record("gifts/\(id)") }

    static func key(of value: Gift) -> UInt { value.id }

    /// The contact whose page the gift starts on is only pre-selected, and anchors the failed-POST check.
    static func createPath(in _: ContactID) -> String { "gifts" }

    /// One contact's gifts. The new record is there because the anchor was posted as a contact. The
    /// page's contact is the anchor while the draft keeps it, so a page shows what the check read.
    static func list(for draft: GiftDraft, in contact: ContactID) -> Locator.List {
        let anchor = draft.contacts.contains(contact) ? contact : draft.contacts.min() ?? contact
        return Locator.List(path: "contacts/\(anchor.rawValue)/gifts", itemsKey: "gifts", paged: false)
    }

    /// Every gift the snapshot holds: the check can read any contact's list.
    static func knownKeys(in _: ContactID, of snapshot: Snapshot) -> Set<UInt> {
        Set(snapshot.directory.gifts.map(\.id))
    }

    static func parse(_ record: JSONObject) -> Gift? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .string(let title)? = record["title"],
              case .string(let description)? = record["description"],
              case .string(let url)? = record["url"],
              case .string(let status)? = record["status"],
              case .string(let date)? = record["date"],
              case .array(let records)? = record["contacts"]
        else { return nil }
        var contacts: Set<ContactID> = []
        for contact in records {
            guard case .object(let contact) = contact, case .integer(let id)? = contact["ID"], id > 0 else { return nil }
            contacts.insert(ContactID(rawValue: UInt(id)))
        }
        return Gift(id: UInt(id), title: title, description: description, url: url, status: GiftStatus(meerkat: status),
                    date: PeriodDate(meerkat: date), contacts: contacts)
    }

    static func draft(of value: Gift) -> GiftDraft {
        GiftDraft(title: value.title, description: value.description, url: value.url, status: value.status,
                  date: value.date, contacts: value.contacts)
    }

    static func newDraft(today _: Date) -> GiftDraft {
        GiftDraft(title: "", description: "", url: "", status: .idea, date: nil, contacts: [])
    }

    static func newDraft(in contact: ContactID, today: Date) -> GiftDraft {
        var draft = newDraft(today: today)
        draft.contacts = [contact]
        return draft
    }

    /// Meerkat trims the title and the link before it stores them.
    static func normalized(_ draft: GiftDraft) -> GiftDraft {
        var draft = draft
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.url = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft
    }

    /// An untouched date is left out, so the server's own string goes back unchanged. The contacts go
    /// with every change: Meerkat refuses a gift without `contact_ids`, unlike an activity.
    static func edits(_ draft: GiftDraft, from base: GiftDraft) -> JSONObject {
        let old = wire(base)
        let edits = wire(draft)
        return edits == old ? [:] : edits.filter { $0.key == "contact_ids" || old[$0.key] != $0.value }
    }

    static func newRecord(_ draft: GiftDraft, in _: ContactID) -> JSONObject { wire(draft) }

    /// In form order, top to bottom.
    static func problems(_ draft: GiftDraft) -> [String] {
        let draft = normalized(draft)
        var problems: [String] = []
        if draft.title.isEmpty { problems.append("Give the gift a title.") }
        if draft.title.unicodeScalars.count > titleLimit {
            problems.append("A title can hold up to \(titleLimit.formatted()) characters.")
        }
        if draft.description.unicodeScalars.count > descriptionLimit {
            problems.append("The notes can hold up to \(descriptionLimit.formatted()) characters.")
        }
        if draft.url.unicodeScalars.count > urlLimit {
            problems.append("A link can hold up to \(urlLimit.formatted()) characters.")
        }
        if draft.contacts.isEmpty { problems.append("Choose at least one person.") }
        return problems
    }

    /// Never nil: a save is an upsert by id, and rebuilding the directory moves the gift between its
    /// contacts' pages.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<Gift>) -> Snapshot? {
        switch change {
        case .saved(let gift): snapshot.replacing(directory: snapshot.directory.upserting(gift))
        case .deleted(let gift): snapshot.replacing(directory: snapshot.directory.removingGift(gift.id))
        }
    }

    private static func wire(_ draft: GiftDraft) -> JSONObject {
        [
            "title": .string(draft.title), "description": .string(draft.description), "url": .string(draft.url),
            "status": .string(draft.status.meerkatValue), "date": .string(draft.date?.meerkatString ?? ""),
            "contact_ids": .array(draft.contacts.sorted().map { .integer(Int64($0.rawValue)) }),
        ]
    }
}
