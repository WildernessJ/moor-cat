import Foundation
import Testing
@testable import MoorCat

@Suite struct ReminderOrderTests {
    @Test func soonestFirst() {
        let reminders = ContactReminders([
            reminder(1, "2027-03-01T00:00:00Z"),
            reminder(2, "2025-06-15T00:00:00Z"),
            reminder(3, "2026-12-05T00:00:00Z"),
        ])
        #expect(reminders.reminders.map(\.id) == [2, 3, 1])
    }

    @Test func sameDayPutsTheLowerIdFirst() {
        let reminders = ContactReminders([
            reminder(9, "2026-12-05T00:00:00Z"),
            reminder(6, "2026-12-05T00:00:00Z"),
            reminder(7, "2026-12-05T00:00:00Z"),
        ])
        #expect(reminders.reminders.map(\.id) == [6, 7, 9])
    }

    @Test func orderDependsOnlyOnTheSetOfReminders() {
        let all = [reminder(1, "2026-01-01T00:00:00Z"), reminder(2, "2026-01-01T00:00:00Z"),
                   reminder(3, "2025-01-01T00:00:00Z")]
        #expect(ContactReminders(all) == ContactReminders(all.reversed()))
    }
}

/// Meerkat's web UI marks a reminder overdue once its day (the UTC day of `remind_at`) is before
/// today's date where the user is (utils/reminderDue.ts).
@Suite struct ReminderOverdueTests {
    private let dueDecember5 = reminder(1, "2026-12-05T00:00:00Z")

    @Test func dueTodayIsNotOverdueAtAnyHour() {
        for zone in ["America/Los_Angeles", "America/New_York", "UTC", "Europe/Berlin", "Asia/Tokyo"] {
            let tz = TimeZone(identifier: zone)!
            for hour in [0, 12, 23] {
                #expect(!dueDecember5.isOverdue(on: CalendarDay(local("2026-12-05", hour: hour, in: tz), in: tz)),
                        "\(zone) \(hour):00")
            }
        }
    }

    @Test func dueYesterdayIsOverdueJustAfterLocalMidnight() {
        for zone in ["America/Los_Angeles", "UTC", "Asia/Tokyo"] {
            let tz = TimeZone(identifier: zone)!
            #expect(dueDecember5.isOverdue(on: CalendarDay(local("2026-12-06", hour: 0, minute: 1, in: tz), in: tz)),
                    "\(zone)")
        }
    }

    /// At 00:01 UTC on December 6 it is still the evening of December 5 in New York, so a
    /// reminder due December 5 is due today there, not overdue.
    @Test func aUSEveningAfterUTCMidnightIsStillToday() {
        let newYork = TimeZone(identifier: "America/New_York")!
        let now = instant("2026-12-06T00:01:00Z")
        #expect(!dueDecember5.isOverdue(on: CalendarDay(now, in: newYork)))
        #expect(dueDecember5.isOverdue(on: CalendarDay(now, in: .gmt)))
        #expect(dueDecember5.isOverdue(on: CalendarDay(instant("2026-12-06T05:00:00Z"), in: newYork)))
    }

    /// East of UTC the local day starts before the UTC one: at 15:00 UTC on December 5 it is
    /// already December 6 in Tokyo.
    @Test func eastOfUTCTheNextDayComesFirst() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        #expect(!dueDecember5.isOverdue(on: CalendarDay(instant("2026-12-05T14:59:59Z"), in: tokyo)))
        #expect(dueDecember5.isOverdue(on: CalendarDay(instant("2026-12-05T15:00:00Z"), in: tokyo)))
        #expect(!dueDecember5.isOverdue(on: CalendarDay(instant("2026-12-05T15:00:00Z"), in: .gmt)))
    }

    @Test func dueLaterIsNotOverdue() {
        #expect(!reminder(1, "2026-12-06T00:00:00Z").isOverdue(on: CalendarDay(instant("2026-12-05T23:59:59Z"), in: .gmt)))
        #expect(!reminder(1, "2027-06-01T00:00:00Z").isOverdue(on: CalendarDay(instant("2026-12-05T12:00:00Z"), in: .gmt)))
    }

    @Test func yearBoundaryComparesCalendarDays() {
        let tz = TimeZone(identifier: "America/Chicago")!
        let newYearsDay = local("2027-01-01", hour: 12, in: tz)
        #expect(reminder(1, "2026-12-31T00:00:00Z").isOverdue(on: CalendarDay(newYearsDay, in: tz)))
        #expect(!reminder(1, "2027-01-01T00:00:00Z").isOverdue(on: CalendarDay(newYearsDay, in: tz)))
    }

    /// Another API client can store a time of day; only its UTC day counts, as in the web UI.
    @Test func aTimeOfDayLaterTodayThatHasPassedIsNotOverdue() {
        let afternoon = reminder(1, "2026-12-05T15:00:00Z")
        #expect(afternoon.day == CalendarDay(2026, 12, 5))
        #expect(!afternoon.isOverdue(on: CalendarDay(instant("2026-12-05T20:00:00Z"), in: .gmt)))
        #expect(afternoon.isOverdue(on: CalendarDay(instant("2026-12-06T00:00:00Z"), in: .gmt)))
    }
}

@Suite struct RecurrenceTests {
    @Test(arguments: [
        ("once", Recurrence.once, "Once"), ("weekly", .weekly, "Weekly"), ("monthly", .monthly, "Monthly"),
        ("quarterly", .quarterly, "Quarterly"), ("six-months", .sixMonths, "Every 6 months"),
        ("yearly", .yearly, "Yearly"),
    ])
    func everyMeerkatValueHasItsCaseAndLabel(_ raw: String, _ recurrence: Recurrence, _ label: String) {
        #expect(Recurrence(meerkat: raw) == recurrence)
        #expect(recurrence.meerkatValue == raw)
        #expect(recurrence.label == label)
    }

    /// A value from a later Meerkat must not fail the refresh: it is kept and shown as sent.
    @Test func anUnknownValueIsKeptAndShownAsSent() {
        let recurrence = Recurrence(meerkat: "fortnightly")
        #expect(recurrence == .other("fortnightly"))
        #expect(recurrence.meerkatValue == "fortnightly")
        #expect(recurrence.label == "fortnightly")
    }
}

private func instant(_ raw: String) -> Date {
    try! Date.ISO8601FormatStyle().parse(raw)
}

private func local(_ day: String, hour: Int, minute: Int = 0, in timeZone: TimeZone) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = day.split(separator: "-").map { Int($0)! }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour,
                                              minute: minute))!
}

private func reminder(_ id: UInt, _ remindAt: String) -> Reminder {
    Reminder(id: id, message: "r\(id)", remindAt: instant(remindAt), recurrence: .once)
}
