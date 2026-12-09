import Foundation

/// One entry of a contact's merged timeline. `noteRows` makes no row for a blank note, so a
/// blank note can't be an entry.
enum TimelineItem: Identifiable, Hashable, Sendable {
    case note(NoteRow)
    case activity(ContactActivity)

    /// Note and activity ids come from different tables and can be equal.
    enum ID: Hashable, Sendable {
        case note(UInt)
        case activity(UInt)
    }

    var id: ID {
        switch self {
        case .note(let item): .note(item.id)
        case .activity(let item): .activity(item.id)
        }
    }

    var date: Date {
        switch self {
        case .note(let item): item.note.date
        case .activity(let item): item.activity.date
        }
    }
}

/// Meerkat's web timeline order (ContactDetailPage.tsx, v1.8.0, stable-sorts notes then activities
/// by date, each already `date DESC, id DESC`): date DESC, then notes before activities, then id
/// DESC. A total order, so the input order never matters.
func contactTimeline(notes: ContactNotes, activities: [ContactActivity]) -> [TimelineItem] {
    let noteItems = noteRows(notes).map(TimelineItem.note)
    return (noteItems + activities.map(TimelineItem.activity)).sorted { a, b in
        if a.date != b.date { return a.date > b.date }
        switch (a.id, b.id) {
        case (.note, .activity): return true
        case (.activity, .note): return false
        case let (.note(x), .note(y)), let (.activity(x), .activity(y)): return x > y
        }
    }
}

extension ContactPage {
    var timeline: [TimelineItem] {
        contactTimeline(notes: person.details.notes, activities: activities)
    }
}
