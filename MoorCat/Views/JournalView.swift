import SwiftUI

/// An id, not the note: the page reads the current snapshot, so a refresh can't leave it showing
/// an edited or deleted note.
struct JournalNoteLink: Hashable {
    let id: UInt
}

struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var noteEditor: RecordEditor<NoteResource>?

    var body: some View {
        content
            .navigationTitle("Journal")
            .navigationDestination(for: JournalNoteLink.self) { JournalNoteView(id: $0.id) }
            .toolbar {
                if model.canEdit {
                    Button("New Journal Note", systemImage: "square.and.pencil", action: newNote)
                }
                SettingsButton()
            }
            .sheet(item: $noteEditor) { NoteEditorSheet(editor: $0) }
    }

    private func newNote() {
        noteEditor = model.editor(.new(in: .journal))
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
                        ContentUnavailableView {
                            Label("No Journal Notes", systemImage: "book")
                        } description: {
                            Text("Journal notes belong to no contact.")
                        } actions: {
                            if model.canEdit {
                                Button("New Journal Note", action: newNote)
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("empty-journal-new-note")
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

private struct JournalRow: View {
    let note: Note

    var body: some View {
        ThumbnailRow(key: note.photoKey) {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.date.formattedMeerkatDay)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(note.content.trimmingCharacters(in: .whitespacesAndNewlines))
                    .lineLimit(4)
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = note.content }
        }
    }
}

struct JournalNoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var noteEditor: RecordEditor<NoteResource>?
    let id: UInt

    var body: some View {
        Group {
            if let note = model.snapshot?.journal.note(id) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(note.content)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("journal-note")
                        NotePhoto(note: note, maxHeight: nil)
                    }
                    .padding()
                }
                .navigationTitle(note.date.formattedMeerkatDay)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if model.canEdit {
                        Button("Edit") { noteEditor = model.editor(.existing(id)) }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Note Unavailable",
                    systemImage: "book",
                    description: Text("It may have been deleted since the last refresh.")
                )
            }
        }
        // Back to the list once the sheet has closed on a deleted note.
        .sheet(item: $noteEditor, onDismiss: { if model.snapshot?.journal.note(id) == nil { dismiss() } }) {
            NoteEditorSheet(editor: $0)
        }
    }
}
