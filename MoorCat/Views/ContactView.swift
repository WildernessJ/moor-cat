import SwiftUI

struct ContactView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.installedMaps) private var installedMaps
    @AppStorage() private var mapsChoice: MapsApp
    @AppStorage() private var historyLayout: ContactHistoryLayout
    let id: ContactID

    var body: some View {
        if let page = model.directory.page(for: id) {
            let settings = model.snapshot?.fieldSettings ?? .default
            let sections = detailSections(for: page.person, settings: settings,
                                          maps: installedMaps.effective(mapsChoice))
            List {
                Section {
                    header(page.person, birthday: settings.shownBirthday(page.person.birthday))
                }
                ForEach(sections.filter { $0.group == .communication }, id: \.group, content: DetailSectionView.init)
                Section("Relationships") {
                    if page.outgoing.isEmpty && page.incoming.isEmpty {
                        Text("None")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.outgoing + page.incoming) { tie in
                        TieRow(tie: tie, gender: settings.shownGender(tie.other.gender),
                               birthday: settings.shownBirthday(tie.other.birthday))
                    }
                }
                ForEach(sections.filter { $0.group != .communication && $0.group != .notes }, id: \.group,
                        content: DetailSectionView.init)
                ReminderSection(rows: reminderRows(for: page.person, today: CalendarDay(.now, in: .current)))
                switch historyLayout {
                case .separate:
                    ActivitySections(activities: page.activities)
                    ForEach(sections.filter { $0.group == .notes }, id: \.group, content: DetailSectionView.init)
                case .timeline:
                    TimelineSections(items: page.timeline)
                }
            }
            .navigationTitle(page.person.displayName)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView(
                "Contact Not Found",
                systemImage: "person.crop.circle.badge.questionmark",
                description: Text("It may have been deleted since the last refresh.")
            )
        }
    }

    private func header(_ person: Person, birthday: PartialDate?) -> some View {
        HStack(spacing: 16) {
            Avatar(person: person, size: 96, resolution: .full)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.displayName)
                    .font(.title2.bold())
                if let birthday {
                    Label(birthday.formatted(), systemImage: "gift")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let circles = headerCircles(for: person) {
                    Label(circles, systemImage: "circle.grid.2x2")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Circles: \(circles)")
                        .accessibilityIdentifier("contact-circles")
                }
                if person.isArchived {
                    Text("Archived")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DetailSectionView: View {
    let section: DetailSection

    var body: some View {
        Section(section.title) {
            ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                DetailRowView(row: row)
            }
        }
    }
}

private struct DetailRowView: View {
    let row: DetailRow

    var body: some View {
        Group {
            if let url = row.action?.url {
                Link(destination: url) { content }
            } else {
                content
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.value }
            ForEach(row.action?.menuLinks ?? [], id: \.self) { link in
                switch link.kind {
                case .message: Link(destination: link.url) { Label("Message", systemImage: "message") }
                case .faceTime: Link(destination: link.url) { Label("FaceTime", systemImage: "video") }
                }
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            Text(row.value)
        }
        .accessibilityElement(children: .combine)
    }

    private var identifier: String {
        switch row.action {
        case .call: "detail-call"
        case .mail: "detail-mail"
        case .map: "detail-map"
        case .open: "detail-website"
        case nil: "detail-text"
        }
    }
}

/// No reminders, no section.
private struct ReminderSection: View {
    let rows: [ReminderRow]

    var body: some View {
        if !rows.isEmpty {
            Section("Reminders") {
                ForEach(rows) { row in
                    ReminderRowView(row: row)
                        .accessibilityIdentifier(row.isOverdue ? "reminder-overdue" : "reminder-row")
                }
            }
        }
    }
}

/// One section per activity, so its participants stay with it; only the first carries the
/// header. No activities, no sections.
private struct ActivitySections: View {
    let activities: [ContactActivity]

    var body: some View {
        ForEach(Array(activities.enumerated()), id: \.element.id) { index, item in
            ActivitySection(item: item, header: index == 0 ? "Activities" : nil)
        }
    }
}

/// One section per entry, like the cards on Meerkat's web timeline; only the first carries the
/// header.
private struct TimelineSections: View {
    let items: [TimelineItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            let header = index == 0 ? "Timeline" : nil
            switch item {
            case .note(_, let row):
                Section {
                    DetailRowView(row: row)
                } header: {
                    if let header { Text(header) }
                }
            case .activity(let activity):
                ActivitySection(item: activity, header: header)
            }
        }
    }
}

private struct ActivitySection: View {
    let item: ContactActivity
    let header: String?

    var body: some View {
        Section {
            ActivityRow(activity: item.activity)
            ForEach(item.others) { person in
                NavigationLink(value: person.id) {
                    Label(person.displayName, systemImage: "person")
                }
                .accessibilityIdentifier("activity-participant")
            }
        } header: {
            if let header { Text(header) }
        }
    }
}

private struct ActivityRow: View {
    let activity: Activity

    var body: some View {
        let location = activity.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = activity.description.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 4) {
            Text(activity.title)
                .font(.headline)
            Text(activity.date.formattedMeerkatDay)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !description.isEmpty {
                Text(description)
                    .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity-row")
    }
}

private struct TieRow: View {
    let tie: Tie
    let gender: String?
    let birthday: PartialDate?

    var body: some View {
        switch tie.other {
        case .contact(let person):
            NavigationLink(value: person.id) { label }
                .accessibilityIdentifier("tie-row-linked")
        case .unlinked:
            label
                .accessibilityIdentifier("tie-row-unlinked")
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text([tie.caption, gender].compactMap(\.self).joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(tie.other.displayName)
            if let birthday {
                Label(birthday.formatted(), systemImage: "gift")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
