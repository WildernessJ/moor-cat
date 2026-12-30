import SwiftUI

/// An id, not the activity: the page reads the current snapshot, so a refresh can't leave it
/// showing an edited or deleted activity.
struct ActivityLink: Hashable {
    let id: UInt
}

struct ActivitiesView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var activityEditor: RecordEditor<ActivityResource>?

    var body: some View {
        content
            .navigationTitle("Activities")
            .navigationDestination(for: ActivityLink.self) { ActivityView(id: $0.id) }
            .toolbar {
                if model.canEdit {
                    Button("New Activity", systemImage: "plus", action: newActivity)
                        .accessibilityIdentifier("activities-new")
                }
                SettingsButton()
            }
            .sheet(item: $activityEditor) { ActivityEditorSheet(editor: $0) }
    }

    private func newActivity() {
        activityEditor = model.editor(.new(in: .tab))
    }

    @ViewBuilder private var content: some View {
        if let directory = model.snapshot?.directory {
            let entries = directory.activityEntries(matching: query)
            List {
                StaleSnapshotBanner()
                ForEach(entries) { entry in
                    NavigationLink(value: ActivityLink(id: entry.id)) {
                        ActivityListRow(entry: entry)
                    }
                    .accessibilityIdentifier("activity-list-row")
                }
            }
            .searchable(text: $query, prompt: "Search activities")
            .overlay {
                if entries.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView {
                            Label("No Activities", systemImage: "calendar")
                        } description: {
                            Text("Add what you did, with or without other people.")
                        } actions: {
                            if model.canEdit {
                                Button("New Activity", action: newActivity)
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("empty-activities-new-activity")
                            }
                        }
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .refreshable { await model.refresh() }
        } else {
            FirstLoadView()
        }
    }
}

private struct ActivityListRow: View {
    let entry: ActivityEntry

    var body: some View {
        let activity = entry.activity
        let location = activity.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = activity.description.trimmingCharacters(in: .whitespacesAndNewlines)
        ThumbnailRow(key: activity.photoKey) {
            VStack(alignment: .leading, spacing: 4) {
                Text(activity.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(activity.formattedDays)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !description.isEmpty {
                    Text(description)
                        .lineLimit(2)
                }
                if !entry.people.isEmpty {
                    Text(entry.people.map(\.displayName).joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        // Without it, the separator starts at the location label's text.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .combine)
    }
}

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var activityEditor: RecordEditor<ActivityResource>?
    let id: UInt

    var body: some View {
        Group {
            if let entry = model.directory.activityEntry(id) {
                List { ActivitySection(item: entry, header: nil, photoHeight: nil, open: nil) }
                    .toolbar {
                        if model.canEdit {
                            Button("Edit") { activityEditor = model.editor(.existing(id)) }
                                .accessibilityIdentifier("activity-edit")
                        }
                    }
            } else {
                ContentUnavailableView(
                    "Activity Unavailable",
                    systemImage: "calendar",
                    description: Text("It may have been deleted since the last refresh.")
                )
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        // Back to the list once the sheet has closed on a deleted activity.
        .sheet(item: $activityEditor, onDismiss: { if model.directory.activityEntry(id) == nil { dismiss() } }) {
            ActivityEditorSheet(editor: $0)
        }
    }
}
