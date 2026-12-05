import Foundation

/// How a reminder repeats. Meerkat validates the value on write, but a later version could add
/// one, so a value Moor Cat doesn't know is kept as `other` and shown as sent instead of failing
/// the refresh.
enum Recurrence: Hashable, Sendable {
    case once, weekly, monthly, quarterly, sixMonths, yearly
    case other(String)

    init(meerkat raw: String) {
        self = switch raw {
        case "once": .once
        case "weekly": .weekly
        case "monthly": .monthly
        case "quarterly": .quarterly
        case "six-months": .sixMonths
        case "yearly": .yearly
        default: .other(raw)
        }
    }

    /// The inverse of `init(meerkat:)`.
    var meerkatValue: String {
        switch self {
        case .once: "once"
        case .weekly: "weekly"
        case .monthly: "monthly"
        case .quarterly: "quarterly"
        case .sixMonths: "six-months"
        case .yearly: "yearly"
        case .other(let raw): raw
        }
    }

    /// Meerkat's English labels (`reminders.recurrence` in its frontend's en.json).
    var label: String {
        switch self {
        case .once: "Once"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .quarterly: "Quarterly"
        case .sixMonths: "Every 6 months"
        case .yearly: "Yearly"
        case .other(let raw): raw
        }
    }
}

/// A reminder on one contact. `remindAt` holds a calendar day as midnight UTC: Meerkat's web UI
/// sends a picked day that way, and the server cuts any time off on save (reminder_controller.go).
struct Reminder: Identifiable, Hashable, Sendable {
    let id: UInt
    let message: String
    let remindAt: Date
    let recurrence: Recurrence
    /// Meerkat also sends the reminder by mail. Meerkat stores no value as false.
    var byMail = false
    /// On completion, the next date counts from the completion day, not from `remindAt`.
    var reoccursFromCompletion = false

    /// Meerkat's web UI rule (utils/reminderDue.ts): overdue once the reminder's UTC day is before
    /// today's date where the user is, so a reminder due today is never overdue that day.
    func isOverdue(now: Date, timeZone: TimeZone) -> Bool {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard let today = utc.date(from: local.dateComponents([.year, .month, .day], from: now)) else {
            return false
        }
        return remindAt < today
    }
}

/// A contact's reminders, soonest first: `remind_at ASC` as `GET /reminders` sends them, then id
/// ascending, so the order depends only on the set of reminders.
struct ContactReminders: Hashable, Sendable {
    let reminders: [Reminder]

    init(_ reminders: [Reminder]) {
        self.reminders = reminders.sorted { a, b in a.remindAt != b.remindAt ? a.remindAt < b.remindAt : a.id < b.id }
    }

    static let empty = ContactReminders([])
}
