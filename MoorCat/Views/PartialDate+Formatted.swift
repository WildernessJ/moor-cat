import Foundation

extension PartialDate {
    /// "17 April 1990 (age 36)", or "17 April" without a year, in the user's locale.
    func formatted(now: Date = .now) -> String {
        // Meerkat's dates are Gregorian whatever calendar the phone uses.
        let gregorian = Calendar(identifier: .gregorian)
        guard let date = gregorian.date(from: DateComponents(year: year ?? 2000, month: month, day: day)) else {
            return ""
        }
        guard let age = age(on: now, calendar: gregorian) else {
            return date.formatted(.dateTime.day().month(.wide))
        }
        return "\(date.formatted(.dateTime.day().month(.wide).year())) (age \(age))"
    }
}
