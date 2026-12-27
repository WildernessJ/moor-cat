import SwiftUI
import WidgetKit

struct RemindersWidget: Widget {
    var body: some WidgetConfiguration {
        // iOS keeps a placed widget by its kind: never rename one.
        StaticConfiguration(kind: "reminders", provider: DigestProvider()) { RemindersWidgetEntryView(entry: $0) }
            .configurationDisplayName("Reminders")
            .description("Reminders that are due today or overdue.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

private struct RemindersWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DigestEntry

    var body: some View {
        RemindersWidgetView(entry: entry, family: family)
            .containerBackground(.background, for: .widget)
            .widgetURL(WidgetLink.reminders.url)
    }
}

struct RemindersWidgetView: View {
    let entry: DigestEntry
    let family: WidgetFamily

    private static let title = "Reminders"
    private static let icon = "bell"

    var body: some View {
        let due = entry.digest?.dueReminders(on: entry.today)
        if family == .accessoryCircular {
            circle(due?.count)
        } else {
            switch due {
            case nil: notice("Open Moor Cat")
            case []?: notice("No reminders due")
            case let due?:
                if family == .accessoryRectangular {
                    rectangle(due)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        WidgetHeader(title: Self.title, systemImage: Self.icon, count: due.count, opens: .reminders)
                        FittingRows(items: due, most: 3) { reminder in
                            let isOverdue = reminder.day < entry.today
                            ContactRow(title: reminder.message,
                                       details: [isOverdue ? "Overdue" : "Today", reminder.contactName],
                                       isUrgent: isOverdue, isWide: family == .systemMedium, contact: reminder.contact)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func notice(_ text: String) -> some View {
        if family == .accessoryRectangular {
            RectangularLines(headline: Self.title, systemImage: Self.icon, lines: [text])
        } else {
            WidgetNotice(title: Self.title, systemImage: Self.icon, text: text, opens: .reminders)
        }
    }

    private func rectangle(_ due: [WidgetDigest.Reminder]) -> some View {
        let overdue = due.count { $0.day < entry.today }
        return RectangularLines(headline: overdue == 0 ? "\(due.count) due" : "\(due.count) due · \(overdue) overdue",
                                systemImage: Self.icon, lines: due.prefix(2).map(\.message))
            .privacySensitive()
    }

    private func circle(_ count: Int?) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "bell.fill")
                    .font(.caption)
                Text(count.map { $0.formatted() } ?? "–")
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .widgetAccentable()
            .padding(4)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.map { $0 == 0 ? "No reminders due" : "\($0) reminder\($0 == 1 ? "" : "s") due" }
            ?? "Reminders: open Moor Cat")
    }
}
