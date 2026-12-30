import SwiftUI

struct ContactListView: View {
    @Environment(AppModel.self) private var model
    /// The pages open above the list, from `RootView`, which a widget's link adds to.
    @Binding var path: NavigationPath
    @State private var query = ""
    /// The sections of the results whose Show All was tapped. A new query closes them again.
    @State private var openSections: Set<String> = []
    @State private var chosenCircle: String?
    @State private var showArchived = false
    @AppStorage() private var sort: ContactSort
    @State private var newContact: RecordEditor<ContactResource>?
    /// A contact the sheet saved; its page opens once the sheet is gone.
    @State private var created: ContactID?
    /// The new contact's birthday reminder being made, handed to its page, which shows its progress
    /// and alert.
    @State private var createdReminder: BirthdayReminderWriter?

    var body: some View {
        let circles = model.directory.circles
        // A circle that a refresh removed no longer filters.
        let circle = chosenCircle.flatMap { circles.contains($0) ? $0 : nil }
        let anyArchived = model.directory.people.contains(where: \.isArchived)
        // Like the circle: once no contact is archived, the switch no longer filters.
        let includeArchived = showArchived && anyArchived
        let results = model.snapshot?.search(query, circle: circle, includeArchived: includeArchived, sort: sort) ?? .empty
        List {
            StaleSnapshotBanner()
            if SearchKey(query: query).isEmpty {
                ForEach(results.people, content: contactLink)
            } else {
                section("Contacts", results.people, of: results, row: contactLink)
                section("Activities", results.activities, of: results) { entry in
                    NavigationLink(value: ActivityLink(id: entry.id)) { ActivityListRow(entry: entry) }
                        .accessibilityIdentifier("search-activity-row")
                }
                section("Notes", results.notes, of: results) { item in
                    NavigationLink(value: NoteLink(id: item.id)) {
                        NoteListRow(note: item.note, owner: item.owner.flatMap(model.directory.person))
                    }
                    .accessibilityIdentifier("search-note-row")
                }
            }
        }
        .onChange(of: query) { openSections = [] }
        .overlay { emptyState(noMatches: results.isEmpty, circle: circle) }
        // With a circle, the search finds only its contacts.
        .searchable(text: $query, prompt: circle == nil ? "Contacts, activities and notes" : "Name, email, phone or relative")
        .refreshable { await model.refresh() }
        .navigationTitle("Contacts")
        .navigationSubtitle(circle ?? "")
        .toolbar {
            if !model.directory.people.isEmpty {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(ContactSort.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.menu)
                    if !circles.isEmpty {
                        Picker("Circle", selection: $chosenCircle) {
                            Text("All Contacts").tag(String?.none)
                            ForEach(circles, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                    }
                    if anyArchived {
                        Toggle("Show Archived", systemImage: "archivebox", isOn: $showArchived)
                    }
                } label: {
                    Label("Sort and Filter", systemImage: circle == nil && !includeArchived
                        ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityIdentifier("contact-filter")
            }
            if model.canEdit {
                Button("New Contact", systemImage: "plus") { newContact = model.editor(.new(in: NoParent())) }
                    .accessibilityIdentifier("contact-add")
            }
            SettingsButton()
        }
        .sheet(item: $newContact, onDismiss: {
            if let created { path.append(created) }
            created = nil
        }) { editor in
            ContactEditorSheet(editor: editor) { id, addsReminder in
                created = id
                createdReminder = addsReminder ? addBirthdayReminder(to: id) : nil
            }
        }
        .navigationDestination(for: ContactID.self) { id in
            ContactView(id: id, birthdayReminder: createdReminder?.contact == id ? createdReminder : nil)
        }
        .navigationDestination(for: ActivityLink.self) { ActivityView(id: $0.id) }
        .navigationDestination(for: NoteLink.self) { NoteView(id: $0.id) }
    }

    private func contactLink(_ person: Person) -> some View {
        NavigationLink(value: person.id) { PersonRow(person: person) }
            .accessibilityIdentifier("contact-row")
    }

    /// Nothing when the search found nothing of this kind.
    @ViewBuilder private func section<Hit: Identifiable>(_ title: String, _ hits: [Hit], of results: SearchResults,
                                                         row: @escaping (Hit) -> some View) -> some View {
        if !hits.isEmpty {
            let limit = openSections.contains(title) ? hits.count : results.sectionLimit ?? hits.count
            Section(title) {
                ForEach(hits.prefix(limit), content: row)
                if hits.count > limit {
                    Button("Show All \(hits.count) \(title)") { openSections.insert(title) }
                        .accessibilityIdentifier("search-show-all")
                }
            }
        }
    }

    /// Makes the new contact's birthday reminder in its own task, as the web app does after the
    /// create: a failure leaves the contact created.
    private func addBirthdayReminder(to id: ContactID) -> BirthdayReminderWriter? {
        guard let person = model.directory.person(id), let birthday = person.birthday,
              let writer = model.birthdayReminderWriter(for: id) else { return nil }
        Task { await writer.addAfterCreate(birthday: birthday, name: person.firstLastName) }
        return writer
    }

    @ViewBuilder private func emptyState(noMatches: Bool, circle: String?) -> some View {
        if model.snapshot == nil {
            FirstLoadView()
        } else if noMatches {
            if query.isEmpty, let circle {
                ContentUnavailableView("No Contacts in \(circle)", systemImage: "person.2")
            } else if query.isEmpty {
                ContentUnavailableView("No Contacts", systemImage: "person.2")
            } else {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}

/// What every tab shows before the first snapshot: the spinner, or the error and Try Again (#26).
struct FirstLoadView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let error = model.refreshError, !model.isRefreshing {
            ContentUnavailableView {
                Label("Couldn't Load Contacts", systemImage: "exclamationmark.icloud")
            } description: {
                Text(AppModel.message(for: error))
            } actions: {
                Button("Try Again") { Task { await model.refresh() } }
            }
        } else {
            ProgressView("Loading contacts…")
        }
    }
}

struct StaleSnapshotBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let error = model.refreshError, let snapshot = model.snapshot {
            let age = snapshot.fetchedAt.formatted(.relative(presentation: .named))
            Section {
                Label("\(AppModel.message(for: error)) Showing contacts from \(age).",
                      systemImage: "exclamationmark.icloud")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PersonRow: View {
    let person: Person

    var body: some View {
        HStack(spacing: 12) {
            Avatar(person: person, size: 36)
            Text(person.displayName)
            if person.isArchived {
                Spacer()
                Text("Archived")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
