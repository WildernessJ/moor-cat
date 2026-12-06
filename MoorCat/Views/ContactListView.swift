import SwiftUI

struct ContactListView: View {
    @Environment(AppModel.self) private var model
    let server: ServerURL
    @State private var query = ""

    var body: some View {
        let people = model.directory.search(query)
        List {
            StaleSnapshotBanner()
            ForEach(people) { person in
                NavigationLink(value: person.id) {
                    PersonRow(person: person)
                }
                .accessibilityIdentifier("contact-row")
            }
        }
        .overlay { emptyState(noMatches: people.isEmpty) }
        .searchable(text: $query, prompt: "Name, email, phone or relative")
        .refreshable { await model.refresh() }
        .navigationTitle("Contacts")
        .toolbar {
            Menu {
                Text(server.url.host() ?? server.url.absoluteString)
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    model.signOut()
                }
                .accessibilityIdentifier("sign-out-button")
            } label: {
                Label("Account", systemImage: "person.crop.circle")
            }
            .accessibilityIdentifier("account-menu")
        }
    }

    @ViewBuilder private func emptyState(noMatches: Bool) -> some View {
        if model.snapshot == nil {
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
        } else if noMatches {
            if query.isEmpty {
                ContentUnavailableView("No Contacts", systemImage: "person.2")
            } else {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}

/// Shown at the top of a list when the last refresh failed and the list comes from older data.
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
