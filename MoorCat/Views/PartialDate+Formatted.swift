import Foundation

extension PartialDate {
    /// The date with the age it gives today, for birthdays.
    func formatted(now: Date = .now) -> String {
        guard let age = age(on: now, calendar: Self.gregorian) else { return formattedDate() }
        return "\(formattedDate()) (age \(age))"
    }

    /// The date alone, for dates where an age would mislead (a death, an anniversary).
    func formattedDate() -> String {
        guard let date = Self.gregorian.date(from: DateComponents(year: year ?? 2000, month: month, day: day)) else {
            return ""
        }
        guard year != nil else { return date.formatted(.dateTime.day().month(.wide)) }
        return date.formatted(.dateTime.day().month(.wide).year())
    }

    // Meerkat's dates are Gregorian whatever calendar the phone uses.
    private static let gregorian = Calendar(identifier: .gregorian)
}
