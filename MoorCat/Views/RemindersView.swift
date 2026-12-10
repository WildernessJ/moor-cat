import SwiftUI

struct RemindersView: View {
    @Environment(AppModel.self) private var model
    @State private var today = CalendarDay(.now, in: .current)

    var body: some View {
        content
            .navigationTitle("Reminders")
            .toolbar { SettingsButton() }
            .tracksToday($today)
    }

    @ViewBuilder private var content: some View {
        if let sections = model.snapshot?.reminderAgenda(today: today) {
            List {
                StaleSnapshotBanner()
                ForEach(sections) { section in
                    Section(section.kind.title(today: today)) {
                        ForEach(section.reminders) { due in
                            NavigationLink(value: due.person.id) {
                                DueReminderRow(due: due)
                            }
                            .accessibilityIdentifier(due.row.isOverdue ? "agenda-overdue" : "agenda-row")
                        }
                    }
                }
            }
            .overlay {
                if sections.isEmpty { ContentUnavailableView("No Reminders", systemImage: "bell") }
            }
            .refreshable { await model.refresh() }
        } else {
            FirstLoadView()
        }
    }
}

private struct DueReminderRow: View {
    let due: DueReminder
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            Avatar(person: due.person, size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(due.person.displayName)
                    .font(.headline)
                ReminderRowView(row: due.row)
            }
        }
    }
}
