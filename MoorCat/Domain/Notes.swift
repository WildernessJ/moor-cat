import Foundation

/// A note on a contact. `date` is the instant Meerkat stores; its web UI writes a picked day as
/// midnight UTC.
struct Note: Identifiable, Hashable, Sendable {
    let id: UInt
    let date: Date
    let content: String
}

/// A contact's notes, newest first: Meerkat's journal order, `date DESC, id DESC`
/// (note_controller.go, v1.8.0), so the order depends only on the set of notes.
struct ContactNotes: Hashable, Sendable {
    let notes: [Note]

    init(_ notes: [Note]) {
        self.notes = notes.sorted { a, b in a.date != b.date ? a.date > b.date : a.id > b.id }
    }

    static let empty = ContactNotes([])
}
