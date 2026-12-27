import WidgetKit

struct DigestEntry: TimelineEntry {
    let date: Date
    let today: CalendarDay
    /// Nil when signed out, or before the app's first refresh.
    let digest: WidgetDigest?

    init(date: Date, digest: WidgetDigest?) {
        self.date = date
        today = CalendarDay(date, in: .current)
        self.digest = digest
    }
}

/// Reads the digest once per timeline and never goes to the network.
struct DigestProvider: TimelineProvider {
    private static let days = 7
    private static let retry: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> DigestEntry { .sample(at: .now) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (DigestEntry) -> Void) {
        completion(context.isPreview ? .sample(at: .now) : DigestEntry(date: .now, digest: try? WidgetDigestStore.shared?.read()))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<DigestEntry>) -> Void) {
        do {
            let digest = try WidgetDigestStore.shared?.read()
            let moments = WidgetSchedule.moments(from: .now, days: Self.days, calendar: .current)
            completion(Timeline(entries: moments.map { DigestEntry(date: $0, digest: digest) }, policy: .atEnd))
        } catch {
            // iOS refuses the read after a restart until the first unlock. The next days must not
            // keep that answer.
            completion(Timeline(entries: [DigestEntry(date: .now, digest: nil)],
                                policy: .after(.now.addingTimeInterval(Self.retry))))
        }
    }
}

extension DigestEntry {
    /// Made-up people for the widget gallery.
    static func sample(at date: Date) -> DigestEntry {
        func day(_ offset: Double) -> CalendarDay { CalendarDay(date.addingTimeInterval(offset * 86_400), in: .current) }
        func birthday(_ name: String, in days: Double, bornIn year: Int, _ id: UInt) -> WidgetDigest.Birthday {
            let next = day(days)
            let date = PartialDate(CalendarDay(year, next.month, min(next.day, 28)), yearKnown: true)
            return WidgetDigest.Birthday(name: name, date: date, opens: ContactID(rawValue: id))
        }
        func reminder(_ message: String, _ name: String, dueIn days: Double, _ id: UInt) -> WidgetDigest.Reminder {
            WidgetDigest.Reminder(day: day(days), message: message, contactName: name, contact: ContactID(rawValue: id))
        }
        return DigestEntry(date: date, digest: WidgetDigest(
            birthdays: [birthday("Inés Park", in: 2, bornIn: 1988, 1), birthday("Theo Lindqvist", in: 9, bornIn: 2019, 2),
                        birthday("Chloé Martin", in: 20, bornIn: 1954, 3), birthday("Sam Okafor", in: 41, bornIn: 1990, 4)],
            reminders: [reminder("Send the photos", "Chloé Martin", dueIn: -3, 3),
                        reminder("Call about the trip", "Sam Okafor", dueIn: 0, 4)]))
    }
}
