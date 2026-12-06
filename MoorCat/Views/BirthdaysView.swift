import SwiftUI
import UIKit

struct BirthdaysView: View {
    @Environment(AppModel.self) private var model
    @State private var today = CalendarDay(.now, in: .current)

    var body: some View {
        content
            .navigationTitle("Birthdays")
            // Posted at midnight and on a time zone change; queued while the app is suspended.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                today = CalendarDay(.now, in: .current)
            }
    }

    @ViewBuilder private var content: some View {
        switch model.snapshot?.upcomingBirthdays(from: today) {
        case nil:
            ProgressView("Loading contacts…")
        case .fieldOff:
            ContentUnavailableView("Birthdays Are Off", systemImage: "gift",
                                   description: Text("Birthdays are switched off in Meerkat's contact field settings."))
        case .list(let entries):
            List {
                StaleSnapshotBanner()
                ForEach(sections(entries)) { section in
                    Section(section.title) {
                        ForEach(section.entries) { entry in
                            NavigationLink(value: entry.celebrant.opens) {
                                BirthdayRow(entry: entry)
                            }
                            .accessibilityIdentifier("birthday-row")
                        }
                    }
                }
            }
            .overlay {
                if entries.isEmpty { ContentUnavailableView("No Birthdays", systemImage: "gift") }
            }
            .refreshable { await model.refresh() }
        }
    }

    /// "Today", then one section per month, with the year when it isn't this year.
    private func sections(_ entries: [UpcomingBirthday]) -> [BirthdaySection] {
        var sections: [BirthdaySection] = []
        for entry in entries {
            let title = entry.daysAway == 0 ? "Today"
                : entry.date.formatted(entry.date.year == today.year ? .dateTime.month(.wide)
                                                                     : .dateTime.month(.wide).year())
            if sections.last?.title == title {
                sections[sections.count - 1].entries.append(entry)
            } else {
                sections.append(BirthdaySection(title: title, entries: [entry]))
            }
        }
        return sections
    }
}

private struct BirthdaySection: Identifiable {
    let title: String
    var entries: [UpcomingBirthday]

    var id: String { title }
}

private struct BirthdayRow: View {
    let entry: UpcomingBirthday
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            avatar
            // Side by side at standard text sizes; the date under the name at accessibility sizes.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.celebrant.displayName)
                    if let caption {
                        Text(caption)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(when)
                    if let turning = entry.turning {
                        Text("turns \(turning)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var avatar: some View {
        switch entry.celebrant {
        case .contact(let person):
            Avatar(person: person, size: 36)
        case .relative:
            Image(systemName: "person.crop.circle")
                .resizable()
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
        }
    }

    /// "Child of Alice Smith and Bob Smith"; each owner's own label when the labels differ.
    private var caption: String? {
        guard case .relative(_, let via, let alsoVia) = entry.celebrant else { return nil }
        let vias = [via] + alsoVia
        if vias.allSatisfy({ $0.label == via.label }) {
            return "\(via.label) of \(vias.map(\.owner.displayName).formatted(.list(type: .and)))"
        }
        return vias.map { "\($0.label) of \($0.owner.displayName)" }.formatted(.list(type: .and))
    }

    private var when: String {
        switch entry.daysAway {
        case 0: "Today"
        case 1: "Tomorrow"
        default: entry.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

private extension CalendarDay {
    /// In UTC, the zone `utcMidnight` is built in, so the day shown is this day.
    func formatted(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = .gmt
        return utcMidnight.formatted(style)
    }
}
