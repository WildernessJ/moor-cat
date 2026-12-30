import Foundation

/// What the search on the Contacts tab lists. With no query, that is the contact list.
struct SearchResults: Sendable {
    let people: [Person]
    /// Newest first, like the notes.
    let activities: [ActivityEntry]
    let notes: [HomedNote]

    static let empty = SearchResults(people: [], activities: [], notes: [])

    var isEmpty: Bool { people.isEmpty && activities.isEmpty && notes.isEmpty }

    /// How many hits a section shows before its Show All row, so that a long section can't push the
    /// others out of reach. Nil when only one section has hits: it shows them all.
    var sectionLimit: Int? {
        [people.isEmpty, activities.isEmpty, notes.isEmpty].count { !$0 } > 1 ? 5 : nil
    }
}

/// The contacts picked for a bulk edit. They stay picked while the search and the filters change.
extension Set<ContactID> {
    /// Adds every contact that the list shows.
    mutating func selectAll(of results: SearchResults) {
        formUnion(results.people.map(\.id))
    }

    /// Without the contacts that a refresh or a delete took away.
    func held(by directory: Directory) -> Set<ContactID> {
        filter { directory.person($0) != nil }
    }
}

extension Snapshot {
    /// The contacts as `Directory.search` finds them, the activities as the Activities tab does, and
    /// every note, on a contact or in the journal, as the Journal tab does. A blank query or a chosen
    /// circle finds contacts only.
    func search(_ query: String, circle: String? = nil, includeArchived: Bool = false,
                sort: ContactSort = .nameAscending) -> SearchResults {
        let people = directory.search(query, circle: circle, includeArchived: includeArchived, sort: sort)
        guard circle == nil, !SearchKey(query: query).isEmpty else {
            return SearchResults(people: people, activities: [], notes: [])
        }
        return SearchResults(people: people, activities: directory.activityEntries(matching: query),
                             notes: homedNotes(matching: query))
    }

    private func homedNotes(matching query: String) -> [HomedNote] {
        let phrase = SearchKey(query: query)
        let onContacts = directory.people.flatMap { person in
            person.details.notes.notes.filter { $0.searchKey.contains(phrase) }
                .map { HomedNote(note: $0, home: .contact(person.id)) }
        }
        return (onContacts + journal.matching(query).map { HomedNote(note: $0, home: .journal) }).newestFirst()
    }

    /// The note with this id, on a contact or in the journal: Meerkat numbers both in one table.
    func note(_ id: UInt) -> HomedNote? {
        if let note = journal.note(id) { return HomedNote(note: note, home: .journal) }
        for person in directory.people {
            if let note = person.details.notes.notes.first(where: { $0.id == id }) {
                return HomedNote(note: note, home: .contact(person.id))
            }
        }
        return nil
    }
}
