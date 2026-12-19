import SwiftUI

/// Overdue is said in words beside the red date, not by colour alone.
struct ReminderRowView: View {
    let row: ReminderRow
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.message)
            labelLayout { due; recurrence }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if row.byMail || row.isFlexible {
                labelLayout {
                    if row.byMail { Label("Email", systemImage: "envelope") }
                    if row.isFlexible { Label("Flexible", systemImage: "arrow.uturn.forward") }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if row.isFlexible {
                Text("When completed, the next reminder counts from the completion date.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Side by side at standard text sizes; one above the other at accessibility sizes, where
    /// side by side would break words across lines.
    private var labelLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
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

extension View {
    /// A reminder row's actions. `complete` and `skip` are nil where the app can't do them, and
    /// `skip` is nil for a `once` reminder (`AppModel.canComplete`).
    /// Not a full swipe: completing a `once` reminder deletes it, and there is no undo.
    func reminderActions(_ row: ReminderRow, completing: Bool, complete: (() -> Void)?, skip: (() -> Void)?,
                         edit: (() -> Void)? = nil) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: false) {
            if let complete {
                Button("Complete", systemImage: "checkmark", action: complete)
                    .tint(.green)
            }
            if let skip {
                Button("Skip", systemImage: "forward.end", action: skip)
                    .tint(.gray)
            }
        }
        .contextMenu {
            if let complete { Button("Complete", systemImage: "checkmark", action: complete) }
            if let skip { Button("Skip", systemImage: "forward.end", action: skip) }
            if let edit { Button("Edit Reminder", systemImage: "pencil", action: edit) }
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.message }
        }
        .accessibilityActions {
            if let complete { Button("Complete", action: complete) }
            if let skip { Button("Skip", action: skip) }
        }
        .overlay(alignment: .trailing) {
            if completing { ProgressView() }
        }
    }
}
