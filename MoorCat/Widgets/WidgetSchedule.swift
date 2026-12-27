import Foundation

enum WidgetSchedule {
    /// `now` and the next `days` local midnights, so a widget changes with the day and needs no
    /// reload. Where clocks skip midnight, the day starts at the first moment it has.
    static func moments(from now: Date, days: Int, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return [now] + (1...days).map { offset in
            calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: today)!)
        }
    }
}
