/// Where a gift stands. Meerkat validates the value on write, but a later version could add one, so
/// a value Moor Cat doesn't know is kept as `other` instead of failing the refresh.
enum GiftStatus: Hashable, Sendable {
    case idea, given, received
    case other(String)

    init(meerkat raw: String) {
        self = switch raw {
        case "idea": .idea
        case "given": .given
        case "received": .received
        default: .other(raw)
        }
    }

    /// The inverse of `init(meerkat:)`.
    var meerkatValue: String {
        switch self {
        case .idea: "idea"
        case .given: "given"
        case .received: "received"
        case .other(let raw): raw
        }
    }

    var label: String {
        switch self {
        case .idea: "Idea"
        case .given: "Given"
        case .received: "Received"
        case .other(let raw): raw
        }
    }

    /// The place of the status on a contact's page, as Meerkat's web app groups the gifts.
    var rank: Int {
        switch self {
        case .idea: 0
        case .given: 1
        case .received: 2
        case .other: 3
        }
    }
}

/// A gift idea, or a gift given or received, shared by every contact in `contacts`. Only Meerkat 2.0
/// has them.
struct Gift: Identifiable, Hashable, Sendable {
    let id: UInt
    let title: String
    let description: String
    /// Any text: Meerkat refuses only the script schemes.
    let url: String
    let status: GiftStatus
    /// Nil is no date, and also a stored one that is no date.
    let date: PeriodDate?
    var contacts: Set<ContactID>
}

/// A gift with the other people it is for or from, in display order.
struct GiftEntry: Identifiable, Hashable, Sendable {
    let gift: Gift
    let people: [Person]

    var id: UInt { gift.id }
}

extension Sequence where Element == Gift {
    /// Meerkat's order, `date DESC, id DESC` on the stored text (gift_controller.go, v2.0.1): a day
    /// comes before its month, a month before its year, and a gift with no date is last.
    func newestFirst() -> [Gift] {
        sorted { a, b in
            let (x, y) = (a.date?.meerkatString ?? "", b.date?.meerkatString ?? "")
            return x != y ? x > y : a.id > b.id
        }
    }
}
