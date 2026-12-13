import Foundation
import Testing
@testable import MoorCat

@Suite struct ReminderAgendaTests {
    private let today = CalendarDay(2026, 12, 6)

    @Test func overdueComeFirstOldestFirstAcrossContacts() {
        let snap = snapshot([
            person(1, "Ada", reminders: [reminder(10, "2026-12-01"), reminder(11, "2026-12-20")]),
            person(2, "Bob", reminders: [reminder(20, "2026-11-15"), reminder(21, "2026-12-05")]),
        ])
        let agenda = snap.reminderAgenda(today: today)
        #expect(agenda.map(\.kind) == [.overdue, .month(year: 2026, month: 12)])
        #expect(ids(agenda) == [[20, 10, 21], [11]])
        #expect(agenda[0].reminders.map(\.person.firstName) == ["Bob", "Ada", "Bob"])
        #expect(agenda[0].reminders.allSatisfy { $0.row.isOverdue })
        #expect(!agenda[1].reminders[0].row.isOverdue)
    }

    /// Meerkat counts only the UTC day, so a time of day later or earlier today is still today.
    @Test func dueTodayGoesInTodayNotOverdue() {
        let snap = snapshot([
            person(1, "Ada", reminders: [reminder(1, "2026-12-06"), reminder(2, "2026-12-06T23:00:00Z"),
                                         reminder(3, "2026-12-05T23:59:59Z")]),
        ])
        let agenda = snap.reminderAgenda(today: today)
        #expect(agenda.map(\.kind) == [.overdue, .today])
        #expect(ids(agenda) == [[3], [1, 2]])
        #expect(agenda[1].reminders.allSatisfy { !$0.row.isOverdue })
    }

    @Test func sameDayOrderIsContactListOrderThenId() {
        let snap = snapshot([
            person(1, "Zed", reminders: [reminder(3, "2026-12-10")]),
            person(2, "Amy", reminders: [reminder(9, "2026-12-10"), reminder(4, "2026-12-10")]),
        ])
        #expect(ids(snap.reminderAgenda(today: today)) == [[4, 9, 3]])
    }

    @Test func eachMonthIsASectionAcrossTheYearEnd() {
        let snap = snapshot([
            person(1, "Ada", reminders: [reminder(1, "2027-03-01"), reminder(2, "2026-12-20"),
                                         reminder(3, "2027-01-03"), reminder(4, "2027-01-31")]),
        ])
        let agenda = snap.reminderAgenda(today: today)
        #expect(agenda.map(\.kind) == [.month(year: 2026, month: 12), .month(year: 2027, month: 1),
                                       .month(year: 2027, month: 3)])
        #expect(ids(agenda) == [[2], [3, 4], [1]])
    }

    @Test func titlesNameTheMonthAndAddTheYearOnlyWhenItIsNotThisYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        let months = calendar.monthSymbols
        #expect(AgendaSection.Kind.overdue.title(today: today) == "Overdue")
        #expect(AgendaSection.Kind.today.title(today: today) == "Today")
        #expect(AgendaSection.Kind.month(year: 2026, month: 12).title(today: today) == months[11])
        let january = AgendaSection.Kind.month(year: 2027, month: 1).title(today: today)
        #expect(january.contains(months[0]) && january.contains("2027"))
    }

    @Test func everyReminderAppearsOnceAndNoSectionIsEmpty() {
        let days = ["2026-10-01", "2026-12-05", "2026-12-06", "2026-12-07", "2027-01-15", "2027-06-30"]
        let people = (1...5).map { contact in
            person(UInt(contact), "P\(contact)", reminders: days.enumerated().map { index, day in
                reminder(UInt(contact * 100 + index), day)
            })
        }
        let agenda = snapshot(people).reminderAgenda(today: today)
        let expected = people.flatMap { $0.details.reminders.reminders.map(\.id) }.sorted()
        #expect(agenda.flatMap { $0.reminders.map(\.id) }.sorted() == expected)
        #expect(agenda.allSatisfy { !$0.reminders.isEmpty })
        #expect(Set(agenda.map(\.kind)).count == agenda.count)
        #expect(agenda.map(\.kind) == [.overdue, .today, .month(year: 2026, month: 12), .month(year: 2027, month: 1),
                                       .month(year: 2027, month: 6)])
    }

    @Test func noRemindersNoSections() {
        #expect(snapshot([]).reminderAgenda(today: today).isEmpty)
        #expect(snapshot([person(1, "Ada", reminders: [])]).reminderAgenda(today: today).isEmpty)
    }

    @Test func tomorrowTodaysReminderIsOverdue() {
        let snap = snapshot([person(1, "Ada", reminders: [reminder(1, "2026-12-06"), reminder(2, "2026-12-01")])])
        #expect(snap.reminderAgenda(today: today).map(\.kind) == [.overdue, .today])
        let tomorrow = snap.reminderAgenda(today: CalendarDay(2026, 12, 7))
        #expect(tomorrow.map(\.kind) == [.overdue])
        #expect(ids(tomorrow) == [[2, 1]])
        #expect(tomorrow[0].reminders.allSatisfy { $0.row.isOverdue })
    }

    /// Meerkat deletes an archived contact's reminders and keeps a deceased contact's, so what
    /// the snapshot holds is shown.
    @Test func archivedAndDeceasedContactsKeepTheirReminders() {
        let snap = snapshot([
            person(1, "Ada", archived: true, reminders: [reminder(1, "2026-12-10")]),
            person(2, "Bob", deceased: true, reminders: [reminder(2, "2026-12-11")]),
        ])
        #expect(ids(snap.reminderAgenda(today: today)) == [[1, 2]])
    }

    @Test func theBadgeCountsOverdueAndTodayAcrossContacts() {
        let snap = snapshot([
            person(1, "Ada", reminders: [reminder(1, "2026-11-30"), reminder(2, "2026-12-06T23:00:00Z"),
                                         reminder(3, "2026-12-07")]),
            person(2, "Bob", reminders: [reminder(4, "2026-12-06"), reminder(5, "2027-01-01")]),
        ])
        #expect(snap.dueReminderCount(today: today) == 3)
        #expect(snap.dueReminderCount(today: CalendarDay(2026, 12, 7)) == 4)
    }

    @Test func noReminderDueMeansNoBadge() {
        #expect(snapshot([]).dueReminderCount(today: today) == 0)
        #expect(snapshot([person(1, "Ada", reminders: [reminder(1, "2026-12-07")])]).dueReminderCount(today: today) == 0)
    }
}

private func ids(_ agenda: [AgendaSection]) -> [[UInt]] {
    agenda.map { $0.reminders.map(\.id) }
}

private func snapshot(_ people: [Person]) -> Snapshot {
    Snapshot(directory: Directory(people: people, rows: []), journal: .empty, fieldSettings: .default, fetchedAt: .now)
}

private func person(_ id: UInt, _ first: String, archived: Bool = false, deceased: Bool = false,
                    reminders: [Reminder]) -> Person {
    Person(id: ContactID(rawValue: id), firstName: first, lastName: "Smith", nickname: "", birthday: nil,
           isArchived: archived, thumbnailJPEG: nil, photo: nil,
           details: ContactDetails(isDeceased: deceased, reminders: ContactReminders(reminders)))
}

/// A bare day is midnight UTC, as Meerkat stores a picked day.
private func reminder(_ id: UInt, _ at: String) -> Reminder {
    let instant = at.count == 10 ? "\(at)T00:00:00Z" : at
    return Reminder(id: id, message: "r\(id)", remindAt: try! Date.ISO8601FormatStyle().parse(instant),
                    recurrence: .once)
}
