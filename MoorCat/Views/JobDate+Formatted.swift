import Foundation

extension JobDate {
    /// "2019", "March 2019" or "March 15, 2019", in the phone's locale.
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

extension Job {
    /// "2019 – Current", "March 2015 – 2019", "Unknown – 2019".
    var dateRange: String {
        let end = switch end {
        case .current: "Current"
        case .ended(let date): date?.formatted() ?? "Unknown"
        }
        return "\(start?.formatted() ?? "Unknown") – \(end)"
    }
}
