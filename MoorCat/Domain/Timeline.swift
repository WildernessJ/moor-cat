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
