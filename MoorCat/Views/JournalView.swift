import SwiftUI

/// An id, not the note: the page reads the current snapshot, so a refresh can't leave it showing
/// an edited or deleted note.
struct NoteLink: Hashable {
    let id: UInt
}

struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var noteEditor: RecordEditor<NoteResource>?

    var body: some View {
        content
            .navigationTitle("Journal")
            .navigationDestination(for: NoteLink.self) { NoteView(id: $0.id) }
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
                    NavigationLink(value: NoteLink(id: note.id)) {
                        NoteListRow(note: note, owner: nil)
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

struct NoteListRow: View {
    let note: Note
    /// The contact that the note is on.
    let owner: Person?

    var body: some View {
        ThumbnailRow(key: note.photoKey) {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.date.formattedMeerkatDay)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(note.content.trimmingCharacters(in: .whitespacesAndNewlines))
                    .lineLimit(4)
                if let owner {
                    Text(owner.displayName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = note.content }
        }
    }
}

/// One whole note, on a contact or in the journal.
struct NoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var noteEditor: RecordEditor<NoteResource>?
    let id: UInt

    var body: some View {
        Group {
            if let item = model.snapshot?.note(id) {
                List {
                    Section {
                        Text(item.note.content)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("journal-note")
                        NotePhoto(note: item.note, maxHeight: nil)
                    }
                    if let owner = item.owner.flatMap(model.directory.person) {
                        Section("Contact") {
                            NavigationLink(value: owner.id) {
                                Label(owner.displayName, systemImage: "person")
                            }
                            .accessibilityIdentifier("note-contact")
                        }
                    }
                }
                .navigationTitle(item.note.date.formattedMeerkatDay)
                .toolbar {
                    if model.canEdit {
                        Button("Edit") { noteEditor = model.editor(.existing(id)) }
                            .accessibilityIdentifier("note-edit")
                    }
                }
            } else {
                ContentUnavailableView(
                    "Note Unavailable",
                    systemImage: "note.text",
                    description: Text("It may have been deleted since the last refresh.")
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // Back to the list once the sheet has closed on a deleted note.
        .sheet(item: $noteEditor, onDismiss: { if model.snapshot?.note(id) == nil { dismiss() } }) {
            NoteEditorSheet(editor: $0)
        }
    }
}
