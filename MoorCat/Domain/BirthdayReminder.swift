import Foundation

// Port of findBirthdayReminder, computeNextBirthdayOccurrence and buildBirthdayReminderPayload from
// Meerkat's frontend/src/utils/birthdayReminder.ts, and of the birthday save in
// frontend/src/ContactDetailPage.tsx (v1.8.0).
// MIT License, Copyright (c) 2024 Frederic Buchner.

/// Meerkat has no birthday-reminder type. Its web app takes a contact's yearly reminder on the
/// birthday as the birthday reminder, and moves or deletes it when the birthday changes; the server
/// does neither.
enum BirthdayReminder {
    /// The earliest yearly reminder, not counted from completion, whose UTC month and day are the
    /// birthday's. A Feb 29 birthday also matches Feb 28, where a yearly reminder sits in a common
    /// year, and Mar 1, where older ones rolled over.
    static func find(in reminders: [Reminder], for birthday: PartialDate) -> Reminder? {
        reminders
            .filter { $0.recurrence == .yearly && !$0.reoccursFromCompletion && falls($0.day, on: birthday) }
            .min { ($0.remindAt, $0.id) < ($1.remindAt, $1.id) }
    }

    /// The birthday's first day after `today`, the user's own date. On the birthday itself it is next
    /// year's: Meerkat's daily mail already lists today's birthdays. Feb 29 falls on Feb 28 in a
    /// common year, where Meerkat's yearly step puts it too.
    static func nextOccurrence(of birthday: PartialDate, after today: CalendarDay) -> CalendarDay {
        func on(_ year: Int) -> CalendarDay {
            CalendarDay(year, birthday.month, min(birthday.day, daysIn(month: birthday.month, year: year)))
        }
        let thisYear = on(today.year)
        return thisYear > today ? thisYear : on(today.year + 1)
    }

    /// The reminder the web app's switch makes, with its English message (`reminders.birthdayMessage`).
    /// `name` is first and last name, as its `contactDisplayName` gives by default.
    static func newDraft(for birthday: PartialDate, name: String, today: CalendarDay) -> ReminderDraft {
        ReminderDraft(message: "Birthday of \(name)", day: nextOccurrence(of: birthday, after: today),
                      recurrence: .yearly, byMail: true, countsFromCompletion: false)
    }

    private static func falls(_ day: CalendarDay, on birthday: PartialDate) -> Bool {
        if (day.month, day.day) == (birthday.month, birthday.day) { return true }
        guard (birthday.month, birthday.day) == (2, 29) else { return false }
        return (day.month, day.day) == (2, 28) || (day.month, day.day) == (3, 1)
    }
}

/// A saved birthday edit that can move a reminder: the old birthday, and the new one or nil when
/// cleared. A change of the year alone counts, as in the web app, which moves the reminder to the
/// next occurrence whenever a previous birthday was saved over.
struct BirthdayChange: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        /// Only the day changes; message, mail and recurrence stay.
        case move(Reminder, to: CalendarDay)
        case delete(Reminder)
    }

    let old: PartialDate
    let new: PartialDate?

    /// Nil when no reminder can follow: there was no birthday, or it stayed the same.
    init?(from old: PartialDate?, to new: PartialDate?) {
        guard let old, new != old else { return nil }
        self.old = old
        self.new = new
    }

    /// The old birthday's reminder moves to the new birthday's next occurrence, or is deleted when
    /// the birthday was cleared. Nil when the old birthday has no reminder, or it already sits on
    /// that day.
    func step(for reminders: [Reminder], today: CalendarDay) -> Step? {
        guard let reminder = BirthdayReminder.find(in: reminders, for: old) else { return nil }
        guard let new else { return .delete(reminder) }
        let day = BirthdayReminder.nextOccurrence(of: new, after: today)
        return reminder.day == day ? nil : .move(reminder, to: day)
    }
}
