import Foundation

extension PeriodDate {
    func formatted() -> String {
        let components: DateComponents
        let style: Date.FormatStyle
        switch self {
        case .year(let year):
            components = DateComponents(year: year, month: 1, day: 1)
            style = .dateTime.year()
        case .month(let year, let month):
            components = DateComponents(year: year, month: month, day: 1)
            style = .dateTime.month(.wide).year()
        case .day(let year, let month, let day):
            components = DateComponents(year: year, month: month, day: day)
            style = .dateTime.day().month(.wide).year()
        }
        guard let date = Self.gregorian.date(from: components) else { return meerkatString }
        return date.formatted(style)
    }

    // Meerkat's dates are Gregorian whatever calendar the phone uses.
    private static let gregorian = Calendar(identifier: .gregorian)
}

extension Period {
    /// The line under a relationship, in the words of Meerkat's web UI; nil when there are no dates.
    func caption(today: CalendarDay) -> String? {
        switch (start, end) {
        case (nil, .current): nil
        case (let start?, .current): "\(start.firstDay > today ? "Starting" : "Since") \(start.formatted())"
        case (_, .ended(nil)): "Ended"
        case (nil, .ended(let end?)): "Ended \(end.formatted())"
        case (let start?, .ended(let end?)): "\(start.formatted()) – \(end.formatted())"
        }
    }
}

extension Job {
    var dateRange: String {
        let end = switch end {
        case .current: "Current"
        case .ended(let date): date?.formatted() ?? "Unknown"
        }
        return "\(start?.formatted() ?? "Unknown") – \(end)"
    }
}
