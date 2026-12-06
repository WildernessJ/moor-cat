import Foundation

extension PartialDate {
    /// The first day on or after `today` this date is celebrated. A Feb 29 birthday falls on
    /// Mar 1 in a common year, the day `age(on:calendar:)` counts the year as reached.
    func nextOccurrence(onOrAfter today: CalendarDay) -> CalendarDay {
        func on(_ year: Int) -> CalendarDay {
            day <= daysIn(month: month, year: year) ? CalendarDay(year, month, day) : CalendarDay(year, month + 1, 1)
        }
        let thisYear = on(today.year)
        return thisYear >= today ? thisYear : on(today.year + 1)
    }
}

/// How an unlinked relative is reached: through one contact's relationship row.
struct Via: Hashable, Sendable {
    let owner: Person
    /// From the owner's side: "Child" means the relative is the owner's child.
    let label: String
    let rowID: UInt
}

enum Celebrant: Hashable, Sendable {
    case contact(Person)
    /// Rows on several owners with the same folded name and birthday are one person. `via` is
    /// the first owner in display order.
    case relative(name: String, via: Via, alsoVia: [Via])

    var displayName: String {
        switch self {
        case .contact(let person): return person.displayName
        case .relative(let name, _, _):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Unnamed" : trimmed
        }
    }

    /// Where a tap goes: the contact itself, or the relative's first owner.
    var opens: ContactID {
        switch self {
        case .contact(let person): person.id
        case .relative(_, let via, _): via.owner.id
        }
    }
}

struct UpcomingBirthday: Identifiable, Hashable, Sendable {
    enum ID: Hashable, Sendable {
        case contact(ContactID)
        case row(UInt)
    }

    let celebrant: Celebrant
    let birthday: PartialDate
    let date: CalendarDay
    /// 0 is today.
    let daysAway: Int
    /// The age reached on `date`; nil when the year is unknown or the result is under 1.
    let turning: Int?

    var id: ID {
        switch celebrant {
        case .contact(let person): .contact(person.id)
        case .relative(_, let via, _): .row(via.rowID)
        }
    }
}

enum UpcomingBirthdays: Hashable, Sendable {
    /// The account switched the birthday field off, so Moor Cat hides birthdays, as ContactView does.
    case fieldOff
    /// Every included birthday exactly once, soonest first.
    case list([UpcomingBirthday])

    var entries: [UpcomingBirthday]? {
        switch self {
        case .fieldOff: nil
        case .list(let entries): entries
        }
    }
}

extension Snapshot {
    /// Contacts, and relatives known only from a contact's relationship row, each within a year
    /// of `today`. Archived and deceased contacts are left out, and so are their rows' relatives,
    /// as Meerkat does. A row linked to a contact in the snapshot is that contact's entry.
    func upcomingBirthdays(from today: CalendarDay) -> UpcomingBirthdays {
        guard fieldSettings.enabled.contains(.birthday) else { return .fieldOff }
        let people = directory.people
        let byID = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        let rank = Dictionary(uniqueKeysWithValues: people.enumerated().map { ($1.id, $0) })
        func celebrated(_ person: Person) -> Bool { !person.isArchived && !person.details.isDeceased }

        var celebrants: [(Celebrant, PartialDate)] = people.compactMap { person in
            guard celebrated(person), let birthday = person.birthday else { return nil }
            return (.contact(person), birthday)
        }

        struct Sighting {
            let via: Via
            let name: String
            let birthday: PartialDate
        }
        struct SamePerson: Hashable {
            let foldedName: String
            let birthday: PartialDate
        }
        var merged: [SamePerson: [Sighting]] = [:]
        var unnamed: [[Sighting]] = []
        for row in directory.rows {
            guard let birthday = row.birthday, row.linked.flatMap({ byID[$0] }) == nil,
                  let owner = byID[row.owner], celebrated(owner)
            else { continue }
            let sighting = Sighting(via: Via(owner: owner, label: row.label, rowID: row.id), name: row.name,
                                    birthday: birthday)
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                unnamed.append([sighting])
            } else {
                merged[SamePerson(foldedName: Directory.fold(name), birthday: birthday), default: []].append(sighting)
            }
        }
        for group in Array(merged.values) + unnamed {
            let sightings = group.sorted { a, b in
                (rank[a.via.owner.id] ?? 0, a.via.rowID) < (rank[b.via.owner.id] ?? 0, b.via.rowID)
            }
            let first = sightings[0]
            let relative = Celebrant.relative(name: first.name, via: first.via,
                                              alsoVia: sightings.dropFirst().map(\.via))
            celebrants.append((relative, first.birthday))
        }

        let entries = celebrants.map { celebrant, birthday in
            let date = birthday.nextOccurrence(onOrAfter: today)
            let turning = birthday.year.map { date.year - $0 }.flatMap { $0 >= 1 ? $0 : nil }
            return UpcomingBirthday(celebrant: celebrant, birthday: birthday, date: date,
                                    daysAway: today.days(until: date), turning: turning)
        }
        return .list(entries.sorted { a, b in
            if a.date != b.date { return a.date < b.date }
            switch a.celebrant.displayName.localizedStandardCompare(b.celebrant.displayName) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return Self.tieBreak(a.id) < Self.tieBreak(b.id)
            }
        })
    }

    /// Contacts before relatives, then by id, so the order depends only on the data.
    private static func tieBreak(_ id: UpcomingBirthday.ID) -> (Int, UInt) {
        switch id {
        case .contact(let contact): (0, contact.rawValue)
        case .row(let rowID): (1, rowID)
        }
    }
}
