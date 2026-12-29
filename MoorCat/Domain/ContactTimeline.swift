import Foundation

/// One entry of a contact's merged timeline. `noteRows` makes no row for a blank note, so a
/// blank note can't be an entry.
enum TimelineItem: Identifiable, Hashable, Sendable {
    case note(NoteRow)
    case activity(ActivityEntry)
    case completion(ReminderCompletion)
    case lifeEvent(LifeEvent)

    /// The ids come from different tables and can be equal.
    enum ID: Hashable, Sendable {
        case note(UInt)
        case activity(UInt)
        case completion(UInt)
        case lifeEvent(UInt)
    }

    var id: ID {
        switch self {
        case .note(let item): .note(item.id)
        case .activity(let item): .activity(item.id)
        case .completion(let item): .completion(item.id)
        case .lifeEvent(let item): .lifeEvent(item.id)
        }
    }

    /// Newest first is this key, descending: the day the row shows, the instant, the kind, the id. Nil
    /// for a life event that has no place in time.
    fileprivate func sortKey(in timeZone: TimeZone) -> (day: CalendarDay, date: Date, kind: Int, id: UInt)? {
        switch self {
        case .note(let item): (CalendarDay(item.note.date, in: .gmt), item.note.date, 3, item.id)
        case .activity(let item): (CalendarDay(item.activity.date, in: .gmt), item.activity.date, 2, item.id)
        case .completion(let item): (CalendarDay(item.completedAt, in: timeZone), item.completedAt, 1, item.id)
        case .lifeEvent(let item): item.day.map { ($0, $0.utcMidnight, 0, item.id) }
        }
    }
}

/// Newest day first, by the day each row shows: a note's and an activity's UTC day, and a
/// completion's day in `timeZone`. Within a day, date DESC, then notes, activities, completions, life
/// events, then id DESC. A total order, so the input order never matters. Life events with no year or
/// no readable date come after everything else, in the order `ContactLifeEvents` gives them.
///
/// Meerkat's web timeline (ContactDetailPage.tsx, v1.8.0) sorts the instants alone. West of UTC
/// that can put a completion shown as the 23rd above a note shown as the 24th. For notes and
/// activities the two orders are the same.
func contactTimeline(notes: ContactNotes, activities: [ActivityEntry], completions: [ReminderCompletion] = [],
                     lifeEvents: ContactLifeEvents = .empty, timeZone: TimeZone = .current) -> [TimelineItem] {
    let items = noteRows(notes).map(TimelineItem.note) + activities.map(TimelineItem.activity)
        + completions.map(TimelineItem.completion) + lifeEvents.events.map(TimelineItem.lifeEvent)
    let dated = items.compactMap { item in item.sortKey(in: timeZone).map { (item: item, key: $0) } }
        .sorted { $0.key > $1.key }
        .map(\.item)
    return dated + items.filter { $0.sortKey(in: timeZone) == nil }
}

extension ContactPage {
    func timeline(completions: [ReminderCompletion]) -> [TimelineItem] {
        contactTimeline(notes: person.details.notes, activities: activities, completions: completions,
                        lifeEvents: person.details.lifeEvents)
    }
}
