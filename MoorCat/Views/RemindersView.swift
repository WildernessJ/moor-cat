import SwiftUI

struct RemindersView: View {
    @Environment(AppModel.self) private var model
    /// From `RootView`, which keeps the one day clock.
    let today: CalendarDay
    @State private var editor: RecordEditor<ReminderResource>?
    @State private var completion: RecordCompleter<ReminderResource>?

    var body: some View {
        content
            .navigationTitle("Reminders")
            .toolbar { SettingsButton() }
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
                            .reminderActions(
                                due.row, completing: completion?.key == due.id && completion?.isBusy == true,
                                complete: model.canComplete(ReminderResource.self, due.id)
                                    ? { completion = model.startCompleting(due.id, after: completion) } : nil,
                                skip: model.canComplete(ReminderResource.self, due.id, .skip)
                                    ? { completion = model.startCompleting(due.id, .skip, after: completion) } : nil,
                                edit: model.canEdit ? { editor = model.editor(.existing(due.id)) } : nil)
                            .accessibilityIdentifier(due.row.isOverdue ? "agenda-overdue" : "agenda-row")
                        }
                    }
                }
            }
            .overlay {
                if sections.isEmpty { ContentUnavailableView("No Reminders", systemImage: "bell") }
            }
            .refreshable { await model.refresh() }
            .sheet(item: $editor) { ReminderEditorSheet(editor: $0) }
            .completionAlert($completion, noun: "reminder")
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
