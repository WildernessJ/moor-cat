import Foundation

/// A Meerkat contact's `ID`. Distinct from relationship row ids so the two cannot be mixed.
struct ContactID: Hashable, Comparable, Sendable {
    let rawValue: UInt
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// A birthday as Meerkat stores it: `YYYY-MM-DD`, or `--MM-DD` when the year is unknown.
/// Only real calendar dates are representable; anything else Meerkat holds (CardDAV can store
/// any string, the validator accepts `2023-02-30`) parses to nil and shows as no birthday.
struct PartialDate: Hashable, Sendable {
    let year: Int?
    let month: Int
    let day: Int

    init?(meerkat raw: String) {
        let s = Array(raw.trimmingCharacters(in: .whitespaces).utf8)
        func number(_ range: Range<Int>) -> Int? {
            var n = 0
            for byte in s[range] {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
                n = n * 10 + Int(byte - UInt8(ascii: "0"))
            }
            return n
        }
        let dash = UInt8(ascii: "-")
        let year: Int?
        let rest: Int
        if s.count == 10, s[4] == dash, s[7] == dash, let y = number(0..<4) {
            year = y
            rest = 5
        } else if s.count == 7, s[0] == dash, s[1] == dash, s[4] == dash {
            year = nil
            rest = 2
        } else {
            return nil
        }
        guard let month = number(rest..<rest + 2), let day = number(rest + 3..<rest + 5),
              (1...12).contains(month),
              (1...Self.daysIn(month: month, year: year)).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Completed years on `date`. A Feb 29 birthday counts as reached on Mar 1 in common years.
    func age(on date: Date, calendar: Calendar) -> Int? {
        guard let year else { return nil }
        let today = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = today.year, let m = today.month, let d = today.day else { return nil }
        let reached = (m, d) >= (month, day)
        return y - year - (reached ? 0 : 1)
    }

    private static func daysIn(month: Int, year: Int?) -> Int {
        switch month {
        case 2:
            guard let year else { return 29 }
            let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            return leap ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

/// One contact record, narrowed to what the first screen needs.
struct Person: Identifiable, Hashable, Sendable {
    let id: ContactID
    let firstName: String
    let lastName: String
    let nickname: String
    let birthday: PartialDate?
    let isArchived: Bool
    /// The 48x48 JPEG thumbnail; nil when the contact has no photo.
    let thumbnailJPEG: Data?
    /// Searched, never shown on this screen.
    let emails: [String]
    let phones: [String]

    /// "Nickname Last" when a nickname exists, else "First Last".
    var displayName: String {
        let given = nickname.isEmpty ? firstName : nickname
        let name = "\(given) \(lastName)".trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Unnamed" : name
    }
}

/// One relationship row, owned by `owner`. `label` is Meerkat's free-text `type`, read from the
/// owner's side: label "Child" means "the other person is the owner's child".
struct RelationshipRow: Hashable, Sendable {
    let id: UInt
    let owner: ContactID
    let label: String
    let linked: ContactID?
    /// The row's own copies. Meerkat does not keep them in sync with a linked contact, so they
    /// are shown only for unlinked people or a link that points outside the snapshot.
    let name: String
    let birthday: PartialDate?
}

/// The other end of a tie, resolved against the snapshot.
enum RelatedPerson: Hashable, Sendable {
    case contact(Person)
    case unlinked(name: String, birthday: PartialDate?)

    var displayName: String {
        switch self {
        case .contact(let person): person.displayName
        case .unlinked(let name, _): name
        }
    }

    var birthday: PartialDate? {
        switch self {
        case .contact(let person): person.birthday
        case .unlinked(_, let birthday): birthday
        }
    }
}

/// One line on the contact page.
struct Tie: Identifiable, Hashable, Sendable {
    enum Direction: Hashable, Sendable {
        /// The row belongs to the page's contact.
        case outgoing
        /// The row belongs to the other person and names the page's contact.
        case incoming
    }

    /// The relationship row's id. A row is outgoing on its owner's page and incoming on its
    /// target's, so ids are unique within one page.
    let id: UInt
    let direction: Direction
    let label: String
    let other: RelatedPerson

    /// Labels are free text, so they are never inverted (Child to Parent); an incoming row
    /// keeps the owner's word and names the owner instead.
    var caption: String {
        switch direction {
        case .outgoing: label
        case .incoming: "\(label) of \(other.displayName)"
        }
    }
}

struct ContactPage: Sendable {
    let person: Person
    let outgoing: [Tie]
    let incoming: [Tie]
}

/// The whole address book as one immutable value. Search and the contact page are pure reads,
/// so views never wait on the network once a snapshot exists.
struct Directory: Sendable {
    private let peopleByID: [ContactID: Person]
    private let outgoingByOwner: [ContactID: [RelationshipRow]]
    private let incomingByTarget: [ContactID: [RelationshipRow]]
    private let sortedIDs: [ContactID]
    private let searchKeys: [ContactID: String]

    /// Later duplicates of a contact or row id win: offset paging can repeat one during a refresh.
    init(people: [Person], rows: [RelationshipRow]) {
        let peopleByID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var seenRows = Set<UInt>()
        let rows = rows.reversed().filter { seenRows.insert($0.id).inserted }.reversed()

        self.peopleByID = peopleByID
        outgoingByOwner = Dictionary(grouping: rows, by: \.owner)
        var incomingByTarget: [ContactID: [RelationshipRow]] = [:]
        for row in rows {
            if let target = row.linked { incomingByTarget[target, default: []].append(row) }
        }
        self.incomingByTarget = incomingByTarget
        sortedIDs = peopleByID.values.sorted { a, b in
            switch a.displayName.localizedStandardCompare(b.displayName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.id < b.id
            }
        }.map(\.id)

        let unlinkedNames = Dictionary(grouping: rows.filter { $0.linked == nil }, by: \.owner)
            .mapValues { $0.map(\.name) }
        searchKeys = peopleByID.mapValues { person in
            let fields = [person.firstName, person.lastName, person.nickname]
                + person.emails + person.phones + (unlinkedNames[person.id] ?? [])
            return Self.fold(fields.joined(separator: "\n"))
        }
    }

    static let empty = Directory(people: [], rows: [])

    /// Every contact id in the snapshot, archived included, ascending.
    var contactIDs: [ContactID] { peopleByID.keys.sorted() }

    /// An empty query lists every non-archived contact. Otherwise every contact whose name,
    /// nickname, email, phone or unlinked relative's name contains each query word, archived
    /// contacts last. A child's name finds the parent, as the server's search does.
    func search(_ query: String) -> [Person] {
        let tokens = Self.fold(query).split(whereSeparator: \.isWhitespace)
        let people = sortedIDs.compactMap { peopleByID[$0] }
        guard !tokens.isEmpty else { return people.filter { !$0.isArchived } }
        let hits = people.filter { person in
            let key = searchKeys[person.id] ?? ""
            return tokens.allSatisfy { key.contains($0) }
        }
        return hits.filter { !$0.isArchived } + hits.filter(\.isArchived)
    }

    /// nil only when `id` is not in the snapshot.
    func page(for id: ContactID) -> ContactPage? {
        guard let person = peopleByID[id] else { return nil }
        let ownRows = outgoingByOwner[id] ?? []
        let outgoing = ownRows.map { row in
            Tie(id: row.id, direction: .outgoing, label: row.label, other: resolve(row.linked, row))
        }
        // A reciprocal row adds nothing: the outgoing row already names that person from this side.
        let linkedFromHere = Set(ownRows.compactMap(\.linked))
        let incoming = (incomingByTarget[id] ?? [])
            .filter { !linkedFromHere.contains($0.owner) }
            .map { row in
                Tie(id: row.id, direction: .incoming, label: row.label, other: resolve(row.owner, row))
            }
        return ContactPage(person: person, outgoing: outgoing, incoming: incoming)
    }

    private func resolve(_ id: ContactID?, _ row: RelationshipRow) -> RelatedPerson {
        if let id, let person = peopleByID[id] { return .contact(person) }
        return .unlinked(name: row.name, birthday: row.birthday)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
