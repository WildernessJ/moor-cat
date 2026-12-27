import Foundation

extension WidgetDigest {
    /// Feb 29 and Mar 1 fall on one day in a common year, so the list from this day has the two in
    /// one name order.
    private static let commonYear = CalendarDay(2001, 1, 1)

    /// No birthdays when the account switched Meerkat's birthday field off, as `RootTab.visible`
    /// hides the tab. The user's own tab switches change nothing here.
    init(_ snapshot: Snapshot) {
        birthdays = snapshot.fieldSettings.enabled.contains(.birthday)
            ? snapshot.upcomingBirthdays(from: Self.commonYear).map {
                Birthday(name: $0.celebrant.displayName, date: $0.birthday, opens: $0.celebrant.opens)
            }
            : []
        reminders = snapshot.remindersInAgendaOrder().map { person, reminder in
            Reminder(day: reminder.day, message: reminder.message.trimmingCharacters(in: .whitespacesAndNewlines),
                     contactName: person.displayName, contact: person.id)
        }
    }
}
