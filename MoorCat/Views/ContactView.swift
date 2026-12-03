import SwiftUI

struct ContactView: View {
    @Environment(AppModel.self) private var model
    let id: ContactID

    var body: some View {
        if let page = model.directory.page(for: id) {
            List {
                Section {
                    header(page.person)
                }
                Section("Relationships") {
                    if page.outgoing.isEmpty && page.incoming.isEmpty {
                        Text("None")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.outgoing + page.incoming) { tie in
                        TieRow(tie: tie)
                    }
                }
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

    private func header(_ person: Person) -> some View {
        HStack(spacing: 16) {
            Avatar(person: person, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.displayName)
                    .font(.title2.bold())
                if let birthday = person.birthday {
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
