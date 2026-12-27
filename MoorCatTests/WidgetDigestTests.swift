import Foundation
import Testing
@testable import MoorCat

@Suite struct WidgetDigestTests {
    /// Leaplings beside Mar 1 birthdays whose names sort the other way: on one day in a common
    /// year, on two days in a leap year.
    private static let people = [
        person(1, "Zed", birthday: "2000-02-29", reminders: [(1, "2027-12-31"), (2, "2028-02-29")]),
        person(2, "Amy", birthday: "1990-03-01", reminders: [(3, "2027-12-20"), (4, "2028-02-29")]),
        person(3, "Mia", birthday: "--03-01"),
        person(4, "Bob", birthday: "2027-12-31", reminders: [(5, "2028-01-01")]),
        person(5, "Archie", birthday: "--01-01", archived: true, reminders: [(6, "2028-01-15")]),
        person(6, "Dora", birthday: "--01-01", deceased: true, reminders: [(7, "2028-01-15")]),
    ]
    private static let rows = [
        Sample.row(10, owner: 1, "Child", name: "Emma", birthday: "2019-01-01"),
        Sample.row(11, owner: 2, "Child", name: "Emma ", birthday: "2019-01-01"),
        Sample.row(12, owner: 2, "Child", name: " ", birthday: "--01-01"),
    ]
    private static let snapshot = Sample.snapshot(Directory(people: people, rows: rows))
    /// From before the first reminder, across a leap day and the common year after it.
    private static let days = (0..<800).map { offset in
        CalendarDay(Date(timeIntervalSince1970: 1_828_828_800 + Double(offset) * 86_400), in: .gmt)
    }

    @Test func aDigestOfOneDayGivesTheBirthdaysTabOnEveryLaterDay() {
        let digest = WidgetDigest(Self.snapshot)
        for day in Self.days {
            let tab = Self.snapshot.upcomingBirthdays(from: day).map {
                WidgetDigest.NextBirthday(name: $0.celebrant.displayName, opens: $0.celebrant.opens, date: $0.date,
                                          daysAway: $0.daysAway, turning: $0.turning)
            }
            #expect(digest.nextBirthdays(from: day) == tab, "\(day)")
        }
        #expect(digest.nextBirthdays(from: CalendarDay(2027, 12, 31)).map(\.name)
            == ["Bob Smith", "Emma", "Unnamed", "Zed Smith", "Amy Smith", "Mia Smith"])
        #expect(digest.nextBirthdays(from: CalendarDay(2028, 12, 1)).map(\.name)
            == ["Bob Smith", "Emma", "Unnamed", "Amy Smith", "Mia Smith", "Zed Smith"])
    }

    @Test func aDigestOfOneDayGivesTheRemindersBadgeAndOrderOnEveryLaterDay() {
        let digest = WidgetDigest(Self.snapshot)
        for day in Self.days {
            let due = digest.dueReminders(on: day)
            let tab = Self.snapshot.reminderAgenda(today: day).filter { [.overdue, .today].contains($0.kind) }
                .flatMap(\.reminders)
            #expect(due.map(\.message) == tab.map(\.row.message), "\(day)")
            #expect(due.map(\.contact) == tab.map(\.person.id), "\(day)")
            #expect(due.map { $0.day < day } == tab.map(\.row.isOverdue), "\(day)")
            #expect(due.count == Self.snapshot.dueReminderCount(today: day), "\(day)")
        }
        #expect(digest.dueReminders(on: CalendarDay(2027, 12, 19)).isEmpty)
        #expect(digest.dueReminders(on: CalendarDay(2027, 12, 31)).map(\.message) == ["r3", "r1"])
        #expect(digest.dueReminders(on: CalendarDay(2029, 1, 1)).count == 7)
    }

    @Test func noBirthdaysWhenTheAccountSwitchedTheFieldOff() {
        let settings = FieldSettings(enabled: FieldSettings.default.enabled.subtracting([.birthday]), customFieldNames: [])
        let digest = WidgetDigest(Self.snapshot.replacing(fieldSettings: settings))
        #expect(digest.birthdays.isEmpty)
        #expect(digest.reminders.count == 7)
    }

    private static func person(_ raw: UInt, _ first: String, birthday: String, archived: Bool = false,
                               deceased: Bool = false, reminders: [(UInt, String)] = []) -> Person {
        var person = Sample.person(raw, first, birthday: birthday, archived: archived)
        person.details = ContactDetails(isDeceased: deceased, reminders: ContactReminders(reminders.map { id, day in
            Reminder(id: id, message: " r\(id)\n", remindAt: try! Date.ISO8601FormatStyle().parse("\(day)T00:00:00Z"),
                     recurrence: .once)
        }))
        return person
    }
}
