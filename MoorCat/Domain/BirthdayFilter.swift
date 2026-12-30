import Foundation

/// Which contacts' birthdays the account lists as upcoming: Meerkat 2.0's birthday circle filter.
/// It never applies to a relative who is known only from a relationship row.
enum BirthdayFilter: Hashable, Sendable {
    case all
    case only(CircleNames)
    case except(CircleNames)

    /// Whether the birthday of a contact in `circles` is listed.
    func passes(circles: [String]) -> Bool {
        switch self {
        case .all: true
        case .only(let names): circles.contains(where: names.contains)
        case .except(let names): !circles.contains(where: names.contains)
        }
    }

    /// The circles that it names, empty for `all`.
    var circles: [String] {
        switch self {
        case .all: []
        case .only(let names), .except(let names): names.names
        }
    }

    /// In Settings and under the title of the Birthdays tab.
    var label: String {
        switch self {
        case .all: "All Contacts"
        case .only(let names): "Only \(names.label)"
        case .except(let names): "All except \(names.label)"
        }
    }
}

extension BirthdayFilter {
    /// Meerkat's `mode` and `circles`. An unknown mode filters nothing, as on the server. So does a mode
    /// with no circle, which the server never stores.
    init(meerkatMode mode: String, circles: [String]) {
        switch (mode, CircleNames(circles)) {
        case ("include", let names?): self = .only(names)
        case ("exclude", let names?): self = .except(names)
        default: self = .all
        }
    }

    var meerkatMode: String {
        switch self {
        case .all: "all"
        case .only: "include"
        case .except: "exclude"
        }
    }
}

/// At least one circle, each once. As Meerkat compares them, names that differ only in letter case or
/// in the space around them are one circle, so two lists of the same circles are equal.
struct CircleNames: Hashable, Sendable {
    /// Trimmed, in the given order, with the first spelling of each.
    let names: [String]
    private let keys: Set<String>

    /// Nil when no name is left.
    init?(_ raw: [String]) {
        var keys: Set<String> = []
        names = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && keys.insert(Self.key($0)).inserted }
        guard !names.isEmpty else { return nil }
        self.keys = keys
    }

    func contains(_ circle: String) -> Bool { keys.contains(Self.key(circle)) }

    /// Nil when it was the only one.
    func removing(_ circle: String) -> CircleNames? {
        CircleNames(names.filter { Self.key($0) != Self.key(circle) })
    }

    static func == (a: Self, b: Self) -> Bool { a.keys == b.keys }
    func hash(into hasher: inout Hasher) { hasher.combine(keys) }

    fileprivate var label: String {
        names.count <= 2 ? names.formatted(.list(type: .and)) : "\(names.count.formatted()) circles"
    }

    private static func key(_ circle: String) -> String {
        circle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The filter while it is edited, when a mode can still have no circle.
struct BirthdayFilterDraft: Equatable, Sendable {
    enum Mode: CaseIterable, Sendable { case all, only, except }

    var mode: Mode
    /// Kept while the mode is `all`, so a change of mode loses no choice.
    private(set) var chosen: CircleNames?

    init(_ filter: BirthdayFilter) {
        mode = switch filter {
        case .all: .all
        case .only: .only
        case .except: .except
        }
        chosen = CircleNames(filter.circles)
    }

    func isChosen(_ circle: String) -> Bool { chosen?.contains(circle) ?? false }

    mutating func toggle(_ circle: String) {
        chosen = isChosen(circle) ? chosen?.removing(circle) : CircleNames((chosen?.names ?? []) + [circle])
    }

    /// What Save sends; nil while the mode needs a circle.
    var filter: BirthdayFilter? {
        switch mode {
        case .all: .all
        case .only: chosen.map(BirthdayFilter.only)
        case .except: chosen.map(BirthdayFilter.except)
        }
    }

    struct Choice: Hashable, Sendable {
        let circle: String
        /// False for a circle that only the filter still names.
        let isInUse: Bool
    }

    /// The circles to choose from, each once: the directory's, then those that only `saved` or this
    /// draft names.
    func choices(inUse circles: [String], saved: BirthdayFilter) -> [Choice] {
        let inUse = CircleNames(circles)
        let named = CircleNames(saved.circles + (chosen?.names ?? []))?.names ?? []
        return (inUse?.names ?? []).map { Choice(circle: $0, isInUse: true) }
            + named.filter { inUse?.contains($0) != true }.map { Choice(circle: $0, isInUse: false) }
    }
}
