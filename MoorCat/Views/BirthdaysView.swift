import SwiftUI

struct BirthdaysView: View {
    @Environment(AppModel.self) private var model
    /// From `RootView`, which keeps the one day clock.
    let today: CalendarDay

    var body: some View {
        content
            .navigationTitle("Birthdays")
            .navigationSubtitle(filter == .all ? "" : filter.label)
            .toolbar { SettingsButton() }
    }

    /// The one that made the list, so not a change still on its way.
    private var filter: BirthdayFilter { model.snapshot?.fieldSettings.birthdayFilter ?? .all }

    @ViewBuilder private var content: some View {
        if let entries = model.snapshot?.upcomingBirthdays(from: today) {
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
                if entries.isEmpty {
                    ContentUnavailableView("No Birthdays", systemImage: "gift", description: filter == .all ? nil
                        : Text("The birthday filter in Settings is “\(filter.label)”, so it can hide birthdays."))
                }
            }
            .refreshable { await model.refresh() }
        } else {
            FirstLoadView()
        }
    }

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

    private var caption: String? {
        guard case .relative(_, let via, let alsoVia) = entry.celebrant else { return nil }
        let vias = [via] + alsoVia
        if vias.allSatisfy({ $0.label == via.label }) {
            return "\(via.label) of \(vias.map(\.owner.displayName).formatted(.list(type: .and)))"
        }
        return vias.map { "\($0.label) of \($0.owner.displayName)" }.formatted(.list(type: .and))
    }

    private var when: String { entry.date.upcomingText(daysAway: entry.daysAway) }
}
