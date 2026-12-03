import Foundation

/// JSON shaped like Meerkat 1.8.0's live payloads (keys and nulls as the server sends them).
enum Fixture {
    static func contact(
        _ id: Int, _ first: String, last: String = "Smith", birthday: String = "",
        archived: Bool = false, thumbnail: String = "", relationships: [[String: Any]]? = []
    ) -> [String: Any] {
        [
            "ID": id, "CreatedAt": "0001-01-01T00:00:00Z", "UpdatedAt": "0001-01-01T00:00:00Z",
            "DeletedAt": NSNull(), "firstname": first, "lastname": last, "nickname": "",
            "gender": "", "email": "", "phone": "", "birthday": birthday, "photo": "",
            "address": "", "archived": archived, "photo_thumbnail": thumbnail,
            "emails": NSNull(), "phones": NSNull(), "circles": NSNull(),
            "relationships": relationships.map { $0 as Any } ?? NSNull(),
        ]
    }

    static func relationship(
        _ id: Int, owner: Int, type: String, name: String, linked: Int? = nil, birthday: String = ""
    ) -> [String: Any] {
        [
            "ID": id, "CreatedAt": "2026-12-01T21:38:05.85206637Z",
            "UpdatedAt": "2026-12-01T21:38:05.85206637Z", "DeletedAt": NSNull(),
            "name": name, "type": type, "gender": "", "birthday": birthday, "contact_id": owner,
            "related_contact_id": linked.map { $0 as Any } ?? NSNull(),
        ]
    }

    static func page(_ contacts: [[String: Any]]?, total: Int, page: Int = 1) -> Data {
        json(["contacts": contacts.map { $0 as Any } ?? NSNull(), "total": total, "page": page, "limit": 100])
    }

    static let me = json([
        "id": 1, "username": "jason", "email": "", "language": "en", "date_format": "iso",
        "is_admin": false, "custom_field_names": NSNull(), "enabled_contact_fields": NSNull(),
    ])

    static func error(_ code: String, _ message: String = "message") -> Data {
        json(["error": ["code": code, "message": message], "timestamp": "2026-12-03T12:00:00Z"])
    }

    static func json(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }
}
