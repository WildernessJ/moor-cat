import Foundation

/// A dated record on a contact's timeline, which Meerkat's web UI fills with notes, activities and
/// reminder completions.
protocol TimelineEntry {
    var id: UInt { get }
    var date: Date { get }
}

extension Sequence where Element: TimelineEntry {
    /// Meerkat's order, `date DESC, id DESC` (note_controller.go and activity_controller.go,
    /// v1.8.0), so the order depends only on the set of entries. Meerkat sorts completions by date
    /// alone.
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
    /// Always nil before Meerkat 2.0.
    var image: PhotoRef?
    let searchKey: SearchKey

    init(id: UInt, date: Date, content: String, image: PhotoRef? = nil) {
        self.id = id
        self.date = date
        self.content = content
        self.image = image
        searchKey = SearchKey(content)
    }

    var photoKey: PhotoKey? { image.map { .item(.note(id), $0) } }
}

/// A contact's notes, newest first.
struct ContactNotes: Hashable, Sendable {
    let notes: [Note]

    init(_ notes: [Note]) {
        self.notes = notes.newestFirst()
    }

    static let empty = ContactNotes([])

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

    func upserting(_ note: Note) -> Journal { Journal(notes.filter { $0.id != note.id } + [note]) }
    func removing(_ id: UInt) -> Journal { Journal(notes.filter { $0.id != id }) }

    /// The search works offline and finds at least what Meerkat's `LIKE` would. A blank query finds
    /// every note.
    func matching(_ query: String) -> [Note] {
        let phrase = SearchKey(query: query)
        return notes.filter { $0.searchKey.contains(phrase) }
    }

    func note(_ id: UInt) -> Note? {
        notes.first { $0.id == id }
    }
}

/// One activity, shared by every contact in `participants`. `date` and `endDate` are stored like a
/// note's date.
struct Activity: Identifiable, Hashable, Sendable, TimelineEntry {
    let id: UInt
    let title: String
    let date: Date
    /// The last day of an activity over several days. Nil before Meerkat 2.0.
    let endDate: Date?
    let location: String
    let description: String
    var participants: Set<ContactID>
    /// Always nil before Meerkat 2.0.
    var image: PhotoRef?
    /// The title, description and location. The participants' names are the directory's.
    let searchKey: SearchKey

    init(id: UInt, title: String, date: Date, endDate: Date?, location: String, description: String,
         participants: Set<ContactID>, image: PhotoRef? = nil) {
        self.id = id
        self.title = title
        self.date = date
        self.endDate = endDate
        self.location = location
        self.description = description
        self.participants = participants
        self.image = image
        searchKey = SearchKey([title, description, location].joined(separator: "\n"))
    }

    var photoKey: PhotoKey? { image.map { .item(.activity(id), $0) } }
}
