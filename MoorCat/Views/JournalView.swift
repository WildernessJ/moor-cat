import SwiftUI

/// An id, not the note: the page reads the current snapshot, so a refresh can't leave it showing
/// an edited or deleted note.
struct JournalNoteLink: Hashable {
    let id: UInt
}

struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    var body: some View {
        content
            .navigationTitle("Journal")
            .navigationDestination(for: JournalNoteLink.self) { JournalNoteView(id: $0.id) }
    }

    @ViewBuilder private var content: some View {
        if let journal = model.snapshot?.journal {
            let notes = journal.matching(query)
            List {
                StaleSnapshotBanner()
                ForEach(notes) { note in
                    NavigationLink(value: JournalNoteLink(id: note.id)) {
                        JournalRow(note: note)
                    }
                    .accessibilityIdentifier("journal-row")
                }
            }
            .searchable(text: $query, prompt: "Search journal")
            .overlay {
                if notes.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("No Journal Notes", systemImage: "book")
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .refreshable { await model.refresh() }
        } else {
            ProgressView("Loading contacts…")
        }
    }
}

private struct JournalRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.date.formattedMeerkatDay)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(note.content.trimmingCharacters(in: .whitespacesAndNewlines))
                .lineLimit(4)
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = note.content }
        }
    }
}

struct JournalNoteView: View {
    @Environment(AppModel.self) private var model
    let id: UInt

    var body: some View {
        if let note = model.snapshot?.journal.note(id) {
            ScrollView {
                Text(note.content)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .accessibilityIdentifier("journal-note")
            }
            .navigationTitle(note.date.formattedMeerkatDay)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView(
                "Note Unavailable",
                systemImage: "book",
                description: Text("It may have been deleted since the last refresh.")
            )
        }
    }
}
