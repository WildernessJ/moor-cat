/// A dated event in a contact's life, such as an anniversary or a wedding. Only Meerkat 2.0 has them.
struct LifeEvent: Identifiable, Hashable, Sendable {
    let id: UInt
    /// Meerkat's free text; its web app offers `LifeEventResource.presets`.
    let type: String
    /// Nil only when the stored date is no real day: the upgrade to 2.0 makes an event of each old
    /// anniversary without a check.
    let date: PartialDate?
    let note: String

    /// Nil when the date has no year or can't be read: such an event has no place in time.
    var day: CalendarDay? {
        guard let date, let year = date.year else { return nil }
        return CalendarDay(year, date.month, date.day)
    }
}

/// A contact's life events in Meerkat's order, `date DESC, id DESC` on the stored text, which puts
/// `--MM-DD` after every year (life_event_controller.go, v2.0.1). Dates that can't be read are last.
struct ContactLifeEvents: Hashable, Sendable {
    let events: [LifeEvent]

    init(_ events: [LifeEvent]) {
        self.events = events.sorted { Self.sortKey($0) > Self.sortKey($1) }
    }

    static let empty = ContactLifeEvents([])

    func upserting(_ event: LifeEvent) -> ContactLifeEvents {
        ContactLifeEvents(events.filter { $0.id != event.id } + [event])
    }

    func removing(_ id: UInt) -> ContactLifeEvents { ContactLifeEvents(events.filter { $0.id != id }) }

    private static func sortKey(_ event: LifeEvent) -> (rank: Int, year: Int, month: Int, day: Int, id: UInt) {
        guard let date = event.date else { return (0, 0, 0, 0, event.id) }
        return (date.year == nil ? 1 : 2, date.year ?? 0, date.month, date.day, event.id)
    }
}
