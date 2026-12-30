/// What the participant picker lists, in order. `pinned` are the people chosen when the picker
/// opened: they come first and stay put while the user ticks and unticks, so a row never jumps
/// away from under a finger.
struct ParticipantChoices: Equatable {
    /// Pinned people the directory holds, in display order, archived ones too, so they can be removed.
    let pinned: [Person]
    /// Pinned ids the directory lacks, such as a contact made since the last refresh.
    let unknown: [ContactID]
    /// Everyone else the search finds, as the contact list orders them.
    let others: [Person]

    init(directory: Directory, pinned ids: Set<ContactID>, query: String) {
        let found = directory.search(query)
        let pinned = directory.people.filter { ids.contains($0.id) }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.pinned = pinned
            unknown = ids.filter { directory.person($0) == nil }.sorted()
        } else {
            let hits = Set(found.map(\.id))
            self.pinned = pinned.filter { hits.contains($0.id) }
            unknown = []
        }
        others = found.filter { !ids.contains($0.id) }
    }
}

extension Set<ContactID> {
    /// Adds the circle's contacts that are not archived. Everyone already in the set stays.
    mutating func add(circle: String, in directory: Directory) {
        formUnion(directory.search("", circle: circle).map(\.id))
    }
}
