import SwiftUI

struct ContactView: View {
    @Environment(AppModel.self) private var model
    let id: ContactID

    var body: some View {
        if let page = model.directory.page(for: id) {
            let settings = model.snapshot?.fieldSettings ?? .default
            let sections = detailSections(for: page.person, settings: settings)
            List {
                Section {
                    header(page.person, showsBirthday: settings.enabled.contains(.birthday))
                }
                ForEach(sections.filter { $0.group == .communication }, id: \.group, content: DetailSectionView.init)
                Section("Relationships") {
                    if page.outgoing.isEmpty && page.incoming.isEmpty {
                        Text("None")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.outgoing + page.incoming) { tie in
                        TieRow(tie: tie)
                    }
                }
                ForEach(sections.filter { $0.group != .communication && $0.group != .notes }, id: \.group,
                        content: DetailSectionView.init)
                ReminderSection(rows: reminderRows(for: page.person, now: .now, timeZone: .current))
                ActivitySections(activities: page.activities)
                ForEach(sections.filter { $0.group == .notes }, id: \.group, content: DetailSectionView.init)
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

    private func header(_ person: Person, showsBirthday: Bool) -> some View {
        HStack(spacing: 16) {
            Avatar(person: person, size: 96, resolution: .full)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.displayName)
                    .font(.title2.bold())
                if showsBirthday, let birthday = person.birthday {
                    Label(birthday.formatted(), systemImage: "gift")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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
                ForEach(rows) { ReminderRowView(row: $0) }
            }
        }
    }
}

/// Overdue is said in words beside the red date, not by colour alone.
private struct ReminderRowView: View {
    let row: ReminderRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.message)
            sideBySideOrStacked { due; recurrence }
                .font(.subheadline)
            if row.byMail || row.isFlexible {
                sideBySideOrStacked {
                    if row.byMail { Label("Email", systemImage: "envelope") }
                    if row.isFlexible { Label("Flexible", systemImage: "arrow.uturn.forward") }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            if row.isFlexible {
                Text("When completed, the next reminder counts from the completion date.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.message }
        }
        .accessibilityIdentifier(row.isOverdue ? "reminder-overdue" : "reminder-row")
    }

    /// Side by side when the labels fit unwrapped, else one above the other. Without `fixedSize`
    /// the row always "fits": SwiftUI wraps each label in a narrow column and breaks words at
    /// large Dynamic Type sizes.
    private func sideBySideOrStacked(@ViewBuilder _ labels: () -> some View) -> some View {
        let labels = labels()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { labels }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 2) { labels }
        }
    }

    private var due: some View {
        Label {
            if row.isOverdue {
                Text("\(Text("Overdue").bold()) \(row.day)")
            } else {
                Text(row.day)
            }
        } icon: {
            Image(systemName: row.isOverdue ? "exclamationmark.circle.fill" : "calendar")
        }
        .foregroundStyle(row.isOverdue ? Color.red : Color.secondary)
    }

    @ViewBuilder private var recurrence: some View {
        if let recurrence = row.recurrence {
            Label(recurrence, systemImage: "repeat")
                .foregroundStyle(.secondary)
        }
    }
}

/// One section per activity, so its participants stay with it; only the first carries the
/// header. No activities, no sections.
private struct ActivitySections: View {
    let activities: [ContactActivity]

    var body: some View {
        ForEach(Array(activities.enumerated()), id: \.element.id) { index, item in
            Section {
                ActivityRow(activity: item.activity)
                ForEach(item.others) { person in
                    NavigationLink(value: person.id) {
                        Label(person.displayName, systemImage: "person")
                    }
                    .accessibilityIdentifier("activity-participant")
                }
            } header: {
                if index == 0 { Text("Activities") }
            }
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
            Text(tie.caption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(tie.other.displayName)
            if let birthday = tie.other.birthday {
                Label(birthday.formatted(), systemImage: "gift")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
