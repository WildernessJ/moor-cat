import Foundation

extension PartialDate {
    /// A birthday with the age that it gives on `reference`.
    func formatted(ageOn reference: AgeReference, now: Date = .now) -> String {
        let age: String? = switch reference {
        case .today: age(on: CalendarDay(now, in: .current)).map { "age \($0)" }
        case .death(let day): age(on: day).map { "died at age \($0)" }
        case .unknown: nil
        }
        return age.map { "\(formattedDate()) (\($0))" } ?? formattedDate()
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
