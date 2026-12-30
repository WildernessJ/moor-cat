import Foundation
@testable import MoorCat

extension AppModel {
    /// What a contact page shows; nil when the person has no photo.
    func fullPhoto(for person: Person) async -> PhotoJPEG? {
        guard let key = person.photoKey else { return nil }
        return await photo(for: key)
    }
}

extension FieldSettings {
    init(enabled: Set<ContactField>, customFieldNames: [String], hidesEmpty: Bool = false, on release: MeerkatRelease = .v1,
         hiding hiddenTabs: Set<ContactTab> = [], me selfContact: ContactID? = nil,
         birthdays birthdayFilter: BirthdayFilter = .all) {
        self.init(release: release, enabled: enabled, customFieldNames: customFieldNames, hidesEmpty: hidesEmpty,
                  hiddenTabs: hiddenTabs, selfContact: selfContact, birthdayFilter: birthdayFilter)
    }
}

extension StoredFieldSettings {
    /// As Meerkat 1.8.0 sends them.
    init(enabled: [String]?, customFieldNames: [String]?, hidesEmpty: Bool) {
        self.init(release: .v1, enabled: enabled, customFieldNames: customFieldNames, hidesEmpty: hidesEmpty,
                  hiddenTabs: [], selfContact: nil)
    }
}

extension RelationshipRow {
    init(id: UInt, owner: ContactID, label: String, linked: ContactID?, name: String, birthday: PartialDate?,
         gender: String = "") {
        self.init(id: id, owner: owner, label: label, linked: linked, name: name, birthday: birthday, gender: gender,
                  period: .undated)
    }
}

extension RelationshipDraft {
    init(label: String, linked: ContactID?, name: String, gender: String, birthday: PartialDate?) {
        self.init(label: label, linked: linked, name: name, gender: gender, birthday: birthday, period: .undated)
    }
}

extension Activity {
    init(id: UInt, title: String, date: Date, location: String, description: String, participants: Set<ContactID>) {
        self.init(id: id, title: title, date: date, endDate: nil, location: location, description: description,
                  participants: participants)
    }
}

extension ActivityDraft {
    init(title: String, day: CalendarDay, location: String, description: String, participants: Set<ContactID>) {
        self.init(title: title, day: day, endDay: nil, location: location, description: description,
                  participants: participants)
    }
}

extension ContactDetails {
    /// Details as Meerkat 1.8.0 sends them, with no pronouns, no note and no life events.
    init(
        emails: [LabeledValue] = [], phones: [LabeledValue] = [], addresses: [PostalAddress] = [],
        urls: [LabeledValue] = [], impps: [LabeledValue] = [], prefix: String = "", middleName: String = "",
        suffix: String = "", organization: String = "", department: String = "", jobTitle: String = "",
        role: String = "", workInformation: String = "", gender: String = "", anniversary: PartialDate? = nil,
        isDeceased: Bool = false, deceasedDate: PartialDate? = nil, howWeMet: String = "", foodPreference: String = "",
        contactInformation: String = "", customFields: [String: String] = [:], employment: EmploymentHistory = .empty,
        notes: ContactNotes = .empty, reminders: ContactReminders = .empty
    ) {
        self.init(emails: emails, phones: phones, addresses: addresses, urls: urls, impps: impps, prefix: prefix,
                  middleName: middleName, suffix: suffix, organization: organization, department: department,
                  jobTitle: jobTitle, role: role, workInformation: workInformation, gender: gender, pronouns: "",
                  anniversary: anniversary, isDeceased: isDeceased, deceasedDate: deceasedDate, howWeMet: howWeMet,
                  foodPreference: foodPreference, contactInformation: contactInformation, note: "",
                  customFields: customFields, employment: employment, notes: notes, reminders: reminders,
                  lifeEvents: .empty)
    }
}

enum Fixture {
    static func contact(
        _ id: Int, _ first: String, last: String = "Smith", birthday: String = "",
        archived: Bool = false, thumbnail: String = "", photo: String = "",
        relationships: [[String: Any]]? = [], details: [String: Any] = [:]
    ) -> [String: Any] {
        let base: [String: Any] = [
            "ID": id, "CreatedAt": "0001-01-01T00:00:00Z", "UpdatedAt": "0001-01-01T00:00:00Z",
            "DeletedAt": NSNull(), "firstname": first, "lastname": last, "nickname": "",
            "gender": "", "email": "", "phone": "", "birthday": birthday, "photo": photo,
            "address": "", "archived": archived, "photo_thumbnail": thumbnail,
            "emails": NSNull(), "phones": NSNull(), "circles": NSNull(),
            "relationships": relationships.map { $0 as Any } ?? NSNull(),
            "addresses": NSNull(), "urls": NSNull(), "impps": NSNull(), "prefix": "", "middle_name": "",
            "suffix": "", "organization": "", "department": "", "job_title": "", "role": "",
            "work_information": "", "anniversary": "", "is_deceased": false, "deceased_date": "",
            "how_we_met": "", "food_preference": "", "contact_information": "", "custom_fields": NSNull(),
        ]
        return base.merging(details) { _, new in new }
    }

    /// `start` and `end` are the dates that Meerkat 2.0 adds; 1.8.0 sends neither key.
    static func relationship(
        _ id: Int, owner: Int, type: String, name: String, linked: Int? = nil, birthday: String = "",
        gender: String = "", start: String? = nil, end: String? = nil
    ) -> [String: Any] {
        var row: [String: Any] = [
            "ID": id, "CreatedAt": "2026-12-01T21:38:05.85206637Z",
            "UpdatedAt": "2026-12-01T21:38:05.85206637Z", "DeletedAt": NSNull(),
            "name": name, "type": type, "gender": gender, "birthday": birthday, "contact_id": owner,
            "related_contact_id": linked.map { $0 as Any } ?? NSNull(),
        ]
        if let start { row["start_date"] = start }
        if let end { row["end_date"] = end }
        return row
    }

    static func job(
        _ id: Int, owner: Int, organization: String = "", department: String = "", jobTitle: String = "",
        role: String = "", start: String = "", end: String = "", notes: String = ""
    ) -> [String: Any] {
        [
            "ID": id, "CreatedAt": "2026-12-04T09:12:44.120931Z", "UpdatedAt": "2026-12-04T09:12:44.120931Z",
            "DeletedAt": NSNull(), "contact_id": owner, "organization": organization, "department": department,
            "job_title": jobTitle, "role": role, "start_date": start, "end_date": end, "notes": notes,
        ]
    }

    /// `contact` is the zero Contact Meerkat always sends with a note. A journal note has no owner.
    static func note(_ id: Int, owner: Int?, date: String, content: String) -> [String: Any] {
        [
            "ID": id, "CreatedAt": "2026-12-04T16:08:01.442161126Z", "UpdatedAt": "2026-12-04T16:08:01.442161126Z",
            "DeletedAt": NSNull(), "date": date, "content": content, "contact_id": owner.map { $0 as Any } ?? NSNull(),
            "contact": contact(0, "", last: "", relationships: nil),
        ]
    }

    /// `contact` is the zero Contact Meerkat always sends with a reminder.
    static func reminder(
        _ id: Int, owner: Int, message: String, remindAt: String, recurrence: String = "once",
        byMail: Any = false, reoccurFromCompletion: Any = NSNull()
    ) -> [String: Any] {
        [
            "ID": id, "CreatedAt": "2026-12-04T16:27:15.235473101Z", "UpdatedAt": "2026-12-04T16:27:15.235473101Z",
            "DeletedAt": NSNull(), "message": message, "by_mail": byMail, "remind_at": remindAt,
            "recurrence": recurrence, "reoccur_from_completion": reoccurFromCompletion, "completed": false, "email_sent": false,
            "last_sent": NSNull(), "contact_id": owner, "contact": contact(0, "", last: "", relationships: nil),
        ]
    }

    /// `reminder_id` is left out when Meerkat holds none.
    static func completion(_ id: Int, of reminder: Int?, owner: Int, message: String, at completedAt: String) -> [String: Any] {
        var completion: [String: Any] = [
            "ID": id, "CreatedAt": completedAt, "UpdatedAt": completedAt, "DeletedAt": NSNull(),
            "contact_id": owner, "message": message, "completed_at": completedAt,
        ]
        if let reminder { completion["reminder_id"] = reminder }
        return completion
    }

    /// `contacts` holds zero Contacts with a real `ID`, and is left out with no participants, as
    /// `GET /activities?include=contacts` sends it.
    static func activity(
        _ id: Int, title: String, date: String, location: String = "", description: String = "", with participants: [Int] = []
    ) -> [String: Any] {
        var activity: [String: Any] = [
            "ID": id, "CreatedAt": "2026-12-04T16:20:11.031552Z", "UpdatedAt": "2026-12-04T16:20:11.031552Z",
            "DeletedAt": NSNull(), "title": title, "description": description, "location": location, "date": date,
        ]
        if !participants.isEmpty { activity["contacts"] = participants.map { contact($0, "", last: "", relationships: nil) } }
        return activity
    }

    /// A life event of Meerkat 2.0, which sends no times with it.
    static func lifeEvent(_ id: Int, owner: Int, type: String = "Anniversary", date: String = "2010-06-12",
                          note: String = "") -> [String: Any] {
        ["ID": id, "contact_id": owner, "type": type, "date": date, "note": note]
    }

    /// A gift of Meerkat 2.0. `contacts` holds only the names of each contact.
    static func gift(_ id: Int, _ title: String, status: String = "idea", date: String = "", description: String = "",
                     url: String = "", for contacts: [Int]) -> [String: Any] {
        [
            "ID": id, "CreatedAt": "2026-12-29T09:00:00.123Z", "UpdatedAt": "2026-12-29T09:00:00.123Z", "title": title,
            "description": description, "url": url, "status": status, "date": date,
            "contacts": contacts.map { ["ID": $0, "firstname": "Alice", "lastname": "Smith", "nickname": "", "circles": []] },
        ]
    }

    /// `GET /export` of Meerkat 2.0 (export_controller.go, v2.0.1), with only the sections that the app
    /// reads and some around them. `note` is the text of a contact's note, which comes before them.
    static func export(_ lifeEvents: [[String: Any]] = [], gifts: [[String: Any]] = [], note: String = "Hi") -> Data {
        let events = lifeEvents.map { event in
            ["ID", "contact_id", "", "type", "date", "note"].map { key in event[key].map { "\($0)" } ?? "Alice Smith" }
        }
        let gifts = gifts.map { gift in
            let ids = (gift["contacts"] as? [[String: Any]] ?? []).map { "\($0["ID"] ?? "")" }
            return ["ID", "title", "description", "url", "status", "date"].map { "\(gift[$0] ?? "")" }
                + [ids.map { _ in "Alice Smith" }.joined(separator: "; "), ids.joined(separator: "; ")]
        }
        let sections: [(String, [[String]])] = [
            ("CONTACTS", [["ID", "First Name", "Note"], ["1", "Alice", ""]]),
            ("NOTES", [["ID", "Contact ID", "Content"], ["7", "1", note]]),
            ("LIFE EVENTS", [["ID", "Contact ID", "Contact Name", "Type", "Date", "Note"]] + events),
            ("GIFTS", [["ID", "Title", "Description", "URL", "Status", "Date", "Contact Names", "Contact IDs"]] + gifts),
            ("REMINDERS", [["ID", "Message"], ["4", "Tea"]]),
        ]
        return Data(sections.map { "=== \($0) ===\n" + csv($1) }.joined(separator: "\n").utf8)
    }

    /// Rows as Go's `encoding/csv` writes them: it quotes a field only when it has to.
    static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { field in
                let plain = !field.unicodeScalars.contains { ",\"\r\n".unicodeScalars.contains($0) } && !field.hasPrefix(" ")
                return plain ? field : "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",") + "\n"
        }.joined()
    }

    static func page(_ contacts: [[String: Any]]?, total: Int, page: Int = 1) -> Data {
        json(["contacts": contacts.map { $0 as Any } ?? NSNull(), "total": total, "page": page, "limit": 100])
    }

    static func journal(_ notes: [[String: Any]]?, total: Int? = nil, page: Int = 1) -> Data {
        json(["notes": notes.map { $0 as Any } ?? NSNull(), "total": total ?? notes?.count ?? 0, "page": page,
              "limit": 100])
    }

    static func activities(_ activities: [[String: Any]]?, total: Int? = nil, page: Int = 1) -> Data {
        json(["activities": activities.map { $0 as Any } ?? NSNull(), "total": total ?? activities?.count ?? 0,
              "page": page, "limit": 100])
    }

    static let me = user()

    /// `GET /users/me` from Meerkat 1.5.0 to 1.7.x: no `hide_empty_contact_fields` key.
    static let meBefore18 = user(hideEmptyFields: nil)

    /// `GET /users/me` before Meerkat 1.5.0: no `enabled_contact_fields` key either.
    static let meBefore15 = json([
        "id": 1, "username": "jason", "email": "", "language": "en", "date_format": "iso", "is_admin": false,
        "custom_field_names": NSNull(), "created_at": "2026-05-01T10:00:00Z", "updated_at": "2026-05-01T10:00:00Z",
    ])

    /// `hideEmptyFields: nil` leaves the key out, as before Meerkat 1.8.0. `hiddenTabs` and
    /// `selfContact` are only in the reply of Meerkat 2.0.
    static func user(_ release: MeerkatRelease = .v1, enabledFields: [String]? = nil, customFieldNames: [String]? = nil,
                     hideEmptyFields: Bool? = false, hiddenTabs: [String] = [], selfContact: Int? = nil) -> Data {
        var body: [String: Any] = [
            "id": 1, "username": "jason", "email": "", "language": "en", "date_format": "iso",
            "is_admin": false, "custom_field_names": customFieldNames.map { $0 as Any } ?? NSNull(),
            "enabled_contact_fields": enabledFields.map { $0 as Any } ?? NSNull(),
        ]
        if let hideEmptyFields { body["hide_empty_contact_fields"] = hideEmptyFields }
        if release == .v2 {
            body["hidden_contact_tabs"] = hiddenTabs
            body["self_contact_id"] = selfContact.map { $0 as Any } ?? NSNull()
        }
        return json(body)
    }

    /// `GET /users/birthday-circle-filter`, only in Meerkat 2.0. No filter unless told otherwise.
    static func birthdayFilter(_ mode: String = "all", _ circles: [String] = []) -> Data {
        json(["mode": mode, "circles": circles])
    }

    /// `photo_thumbnail` as Meerkat after 1.8.0 sends it (`models.ThumbnailURL`, #118).
    static func thumbnailPath(_ id: Int, version: String) -> String {
        "/api/v1/contacts/\(id)/profile_picture?thumbnail=true&v=\(version)"
    }

    /// `photo_thumbnail` as Meerkat 1.8.0 sends it.
    static func thumbnailDataURL(_ jpeg: Data) -> String {
        "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }

    /// Starts like a JPEG; `tag` tells photos apart.
    static func jpeg(_ tag: UInt8 = 0) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, tag, 0xFF, 0xD9])
    }

    static func error(_ code: String, _ message: String = "message", details: [String: Any]? = nil) -> Data {
        var body: [String: Any] = ["code": code, "message": message]
        if let details { body["details"] = details }
        return json(["error": body, "timestamp": "2026-12-03T12:00:00Z"])
    }

    static func json(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }
}
