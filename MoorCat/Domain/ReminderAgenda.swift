import Foundation

/// A reminder in the reminders list, with the contact it belongs to.
struct DueReminder: Identifiable, Hashable, Sendable {
    let person: Person
    let row: ReminderRow

    /// Meerkat's reminder ids are one table's primary keys, so no two contacts share one.
    var id: UInt { row.id }
}

struct AgendaSection: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case overdue, today
        case month(year: Int, month: Int)

        /// A month in today's year shows only its name, as the Birthdays list does.
        func title(today: CalendarDay) -> String {
            switch self {
            case .overdue: "Overdue"
            case .today: "Today"
            case .month(let year, let month):
                CalendarDay(year, month, 1).formatted(year == today.year ? .dateTime.month(.wide)
                                                                         : .dateTime.month(.wide).year())
            }
        }
    }

    let kind: Kind
    /// Never empty.
    let reminders: [DueReminder]

    var id: Kind { kind }
}

extension Snapshot {
    /// Every reminder of every contact once, by day, then by the contact's place in the contact
    /// list, then by id. The order does not depend on today.
    func remindersInAgendaOrder() -> [(person: Person, reminder: Reminder)] {
        directory.people.enumerated().flatMap { rank, person in
            person.details.reminders.reminders.map { (rank: rank, person: person, reminder: $0) }
        }
        .sorted { a, b in (a.reminder.day, a.rank, a.reminder.id) < (b.reminder.day, b.rank, b.reminder.id) }
        .map { ($0.person, $0.reminder) }
    }

    /// Overdue reminders come first, then today's, then one section per month.
    /// Archived and deceased contacts are not left out: Meerkat deletes an archived contact's
    /// reminders and keeps a deceased contact's, and the snapshot holds what the server holds.
    func reminderAgenda(today: CalendarDay) -> [AgendaSection] {
        var sections: [AgendaSection] = []
        var run: (kind: AgendaSection.Kind, reminders: [DueReminder])?
        for entry in remindersInAgendaOrder() {
            let day = entry.reminder.day
            let kind: AgendaSection.Kind = day < today ? .overdue
                : day == today ? .today
                : .month(year: day.year, month: day.month)
            let due = DueReminder(person: entry.person, row: ReminderRow(entry.reminder, today: today))
            if run?.kind == kind {
                run?.reminders.append(due)
            } else {
                if let run { sections.append(AgendaSection(kind: run.kind, reminders: run.reminders)) }
                run = (kind, [due])
            }
        }
        if let run { sections.append(AgendaSection(kind: run.kind, reminders: run.reminders)) }
        return sections
    }

    /// The Reminders tab's badge: reminders overdue or due today (#61). Like the agenda, it counts
    /// every reminder the snapshot holds.
    func dueReminderCount(today: CalendarDay) -> Int {
        directory.people.reduce(0) { total, person in
            total + person.details.reminders.reminders.count { $0.day <= today }
        }
    }
}
