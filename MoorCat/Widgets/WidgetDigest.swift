import Foundation

/// What the widgets draw, and nothing else (ADR-0022). It holds no answer that depends on the day:
/// a widget asks for a day, so a phone that never opens the app still counts down.
struct WidgetDigest: Hashable, Sendable {
    struct Birthday: Hashable, Sendable {
        let name: String
        let date: PartialDate
        let opens: ContactID
    }

    struct Reminder: Hashable, Sendable {
        let day: CalendarDay
        let message: String
        let contactName: String
        let contact: ContactID
    }

    struct NextBirthday: Hashable, Sendable {
        let name: String
        let opens: ContactID
        let date: CalendarDay
        let daysAway: Int
        let turning: Int?
    }

    /// In the Birthdays tab's order for a common year. Birthdays that share a day in any year are in
    /// name order here, so a stable sort by date gives the tab's order on any day.
    let birthdays: [Birthday]
    /// In the Reminders tab's order: by day first.
    let reminders: [Reminder]

    /// Every birthday, soonest first, as the Birthdays tab lists them on `today`.
    func nextBirthdays(from today: CalendarDay) -> [NextBirthday] {
        birthdays.map { birthday in
            let date = birthday.date.nextOccurrence(onOrAfter: today)
            return NextBirthday(name: birthday.name, opens: birthday.opens, date: date,
                                daysAway: today.days(until: date), turning: birthday.date.turning(on: date))
        }
        .sorted { $0.date < $1.date }
    }

    /// Overdue and due on `today`, oldest first. Their count is the Reminders tab's badge.
    func dueReminders(on today: CalendarDay) -> [Reminder] {
        Array(reminders.prefix { $0.day <= today })
    }
}
