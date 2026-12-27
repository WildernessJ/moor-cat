import SwiftUI
import WidgetKit

struct BirthdaysWidget: Widget {
    var body: some WidgetConfiguration {
        // iOS keeps a placed widget by its kind: never rename one.
        StaticConfiguration(kind: "birthdays", provider: DigestProvider()) { BirthdaysWidgetEntryView(entry: $0) }
            .configurationDisplayName("Birthdays")
            .description("The next birthdays of your contacts and their relatives.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct BirthdaysWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DigestEntry

    var body: some View {
        BirthdaysWidgetView(entry: entry, family: family)
            .containerBackground(.background, for: .widget)
            .widgetURL(WidgetLink.birthdays.url)
    }
}

struct BirthdaysWidgetView: View {
    let entry: DigestEntry
    let family: WidgetFamily

    private static let title = "Birthdays"
    private static let icon = "gift"

    var body: some View {
        switch entry.digest?.nextBirthdays(from: entry.today) {
        case nil: notice("Open Moor Cat")
        case []?: notice("No birthdays")
        case let birthdays?:
            if family == .accessoryRectangular {
                rectangle(birthdays)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    WidgetHeader(title: Self.title, systemImage: Self.icon, opens: .birthdays)
                    let isWide = family == .systemMedium
                    FittingRows(items: birthdays, most: isWide ? 5 : 3) { birthday in
                        ContactRow(title: birthday.name, details: birthday.details, isWide: isWide, isSideBySide: isWide,
                                   contact: birthday.opens)
                    }
                }
            }
        }
    }

    @ViewBuilder private func notice(_ text: String) -> some View {
        if family == .accessoryRectangular {
            RectangularLines(headline: Self.title, systemImage: Self.icon, lines: [text])
        } else {
            WidgetNotice(title: Self.title, systemImage: Self.icon, text: text, opens: .birthdays)
        }
    }

    private func rectangle(_ birthdays: [WidgetDigest.NextBirthday]) -> some View {
        let next = birthdays.dropFirst().first.map { ["\($0.when) · \($0.name)"] } ?? []
        return RectangularLines(headline: birthdays[0].name, systemImage: Self.icon,
                                lines: [birthdays[0].details.joined(separator: " · ")] + next,
                                spoken: "Birthdays: " + birthdays.prefix(2).map {
                                    ([$0.name] + $0.details).joined(separator: ", ")
                                }.joined(separator: ". "))
            .privacySensitive()
    }
}

private extension WidgetDigest.NextBirthday {
    var when: String { date.upcomingText(daysAway: daysAway) }
    var details: [String] { [when] + (turning.map { ["turns \($0)"] } ?? []) }
}
