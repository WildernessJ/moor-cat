import Foundation

/// A dated record on a contact's timeline, which Meerkat's web UI fills with notes and activities.
protocol TimelineEntry {
    var id: UInt { get }
    var date: Date { get }
}

extension Sequence where Element: TimelineEntry {
    /// Meerkat's order, `date DESC, id DESC` (note_controller.go and activity_controller.go,
    /// v1.8.0), so the order depends only on the set of entries.
    func newestFirst() -> [Element] {
        sorted { a, b in a.date != b.date ? a.date > b.date : a.id > b.id }
    }
}

/// A note on a contact. `date` is the instant Meerkat stores; its web UI writes a picked day as
/// midnight UTC.
struct Note: Identifiable, Hashable, Sendable, TimelineEntry {
    let id: UInt
    let date: Date
    let content: String
}

/// A contact's notes, newest first.
struct ContactNotes: Hashable, Sendable {
    let notes: [Note]

    init(_ notes: [Note]) {
        self.notes = notes.newestFirst()
    }

    static let empty = ContactNotes([])

    /// Adds the note, or replaces the one with its id.
    func upserting(_ note: Note) -> ContactNotes { ContactNotes(notes.filter { $0.id != note.id } + [note]) }
    func removing(_ id: UInt) -> ContactNotes { ContactNotes(notes.filter { $0.id != id }) }
}

/// Meerkat's notes that belong to no contact, newest first and one per id: offset paging can send
/// a note twice when the list shifts between two pages.
struct Journal: Hashable, Sendable {
    let notes: [Note]

    init(_ notes: [Note]) {
        self.notes = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }).values.newestFirst()
    }

    static let empty = Journal([])

    /// Adds the note, or replaces the one with its id.
    func upserting(_ note: Note) -> Journal { Journal(notes.filter { $0.id != note.id } + [note]) }
    func removing(_ id: UInt) -> Journal { Journal(notes.filter { $0.id != id }) }

    /// Folded like the contact search, so the search works offline and finds at least what
    /// Meerkat's `LIKE` would.
    func matching(_ query: String) -> [Note] {
        let folded = Directory.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !folded.isEmpty else { return notes }
        return notes.filter { Directory.fold($0.content).contains(folded) }
    }

    func note(_ id: UInt) -> Note? {
        notes.first { $0.id == id }
    }
}

/// One activity, shared by every contact in `participants`. `date` is stored like a note's.
struct Activity: Identifiable, Hashable, Sendable, TimelineEntry {
    let id: UInt
    let title: String
    let date: Date
    let location: String
    let description: String
    let participants: Set<ContactID>
}
