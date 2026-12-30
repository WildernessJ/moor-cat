import Foundation

/// Where a note lives: on a contact, or in the journal (`contact_id` null).
enum NoteHome: Hashable, Sendable {
    case contact(ContactID)
    case journal
}

struct HomedNote: Identifiable, Hashable, Sendable, TimelineEntry {
    var note: Note
    let home: NoteHome

    var id: UInt { note.id }
    var date: Date { note.date }

    /// The contact that the note is on; nil in the journal.
    var owner: ContactID? {
        if case .contact(let id) = home { id } else { nil }
    }
}

struct NoteDraft: Equatable, Sendable {
    var content: String
    /// The UTC day, the way Meerkat's web UI stores a picked day and the app shows a note's date.
    var day: CalendarDay
}

enum NoteResource: EditableResource {
    static let maxLength = 5000

    static func locate(_ id: UInt) -> Locator { .record("notes/\(id)") }

    static func key(of value: HomedNote) -> UInt { value.note.id }

    static func createPath(in home: NoteHome) -> String {
        switch home {
        case .contact(let id): "contacts/\(id.rawValue)/notes"
        case .journal: "notes"
        }
    }

    static func list(for _: NoteDraft, in home: NoteHome) -> Locator.List {
        switch home {
        case .contact(let id): Locator.List(path: "contacts/\(id.rawValue)/notes", itemsKey: "notes", paged: false)
        case .journal: Locator.List(path: "notes", itemsKey: "notes", paged: true)
        }
    }

    static func knownKeys(in home: NoteHome, of snapshot: Snapshot) -> Set<UInt> {
        let notes = switch home {
        case .contact(let id): snapshot.directory.page(for: id)?.person.details.notes.notes ?? []
        case .journal: snapshot.journal.notes
        }
        return Set(notes.map(\.id))
    }

    static let replyKey = "note"
    static let expansionKeys: Set<String> = ["contact"]
    static let imageSlot: ImageSlot<HomedNote>? = ImageSlot(item: { .note($0.note.id) }, ref: \.note.image)

    static func parse(_ record: JSONObject) -> HomedNote? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .string(let content)? = record["content"],
              case .string(let rawDate)? = record["date"], let date = WireTime.parse(rawDate)
        else { return nil }
        let home: NoteHome = if case .integer(let owner)? = record["contact_id"], owner > 0 {
            .contact(ContactID(rawValue: UInt(owner)))
        } else {
            .journal
        }
        return HomedNote(note: Note(id: UInt(id), date: date, content: content, image: PhotoRef(meerkat: record["image"])),
                         home: home)
    }

    static func draft(of value: HomedNote) -> NoteDraft {
        NoteDraft(content: value.note.content, day: CalendarDay(value.note.date, in: .gmt))
    }

    /// Today on this phone's calendar, sent as that day at midnight UTC, as Meerkat's web UI does.
    static func newDraft(today: Date) -> NoteDraft {
        NoteDraft(content: "", day: CalendarDay(today, in: .current))
    }

    /// An untouched date is left out, so the server's own string, with any time of day another
    /// client stored, goes back unchanged.
    static func edits(_ draft: NoteDraft, from base: NoteDraft) -> JSONObject {
        var edits: JSONObject = [:]
        if draft.content != base.content { edits["content"] = .string(draft.content) }
        if draft.day != base.day { edits["date"] = .string(draft.day.wireMidnight) }
        return edits
    }

    static func newRecord(_ draft: NoteDraft, in home: NoteHome) -> JSONObject {
        var record: JSONObject = ["content": .string(draft.content), "date": .string(draft.day.wireMidnight)]
        if case .contact(let id) = home { record["contact_id"] = .integer(Int64(id.rawValue)) }
        return record
    }

    static func problems(_ draft: NoteDraft) -> [String] {
        if draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return ["Write something first."] }
        // Meerkat's validator counts runes, which are Unicode scalars.
        if draft.content.unicodeScalars.count > maxLength {
            return ["A note can hold up to \(maxLength.formatted()) characters."]
        }
        return []
    }

    /// Built from the server's reply, not the draft.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<HomedNote>) -> Snapshot? {
        let (value, saved) = switch change {
        case .saved(let value): (value, true)
        case .deleted(let value): (value, false)
        }
        let note = value.note
        switch value.home {
        case .journal:
            return snapshot.replacing(journal: saved ? snapshot.journal.upserting(note) : snapshot.journal.removing(note.id))
        case .contact(let id):
            let directory = snapshot.directory.updatingDetails(of: id) { details in
                details.notes = saved ? details.notes.upserting(note) : details.notes.removing(note.id)
            }
            return directory.map { snapshot.replacing(directory: $0) }
        }
    }
}
