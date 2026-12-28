import SwiftUI

/// A period date at the precision Meerkat stores: a year, a month or a day. Add when there is none,
/// Remove when `removable`.
struct PeriodDateRows: View {
    let title: String
    @Binding var date: PeriodDate?
    let id: String
    var removable = true
    /// The latest day the pickers offer, for a date that can't be in the future.
    var latest: CalendarDay?

    var body: some View {
        if let current = date {
            Picker("\(title) Precision", selection: Binding(get: { current.precision }, set: {
                date = current.at($0)
            })) {
                ForEach(PeriodDatePrecision.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("\(id)-precision")
            picker(current)
                .accessibilityIdentifier(id)
            if removable {
                Button("Remove \(title)", role: .destructive) { date = nil }
            }
        } else {
            Button("Add \(title)", systemImage: "plus") { date = .year(CalendarDay(.now, in: .current).year) }
                .accessibilityIdentifier("\(id)-add")
        }
    }

    @ViewBuilder private func picker(_ current: PeriodDate) -> some View {
        if case .day = current {
            let selection = Binding(get: { current.firstDay.pickerDate }, set: { picked in
                let day = CalendarDay(picked, in: .current)
                date = .day(year: day.year, month: day.month, day: day.day)
            })
            if let latest {
                DatePicker(title, selection: selection, in: ...latest.pickerDate, displayedComponents: .date)
            } else {
                DatePicker(title, selection: selection, displayedComponents: .date)
            }
        } else {
            YearMonthPicker(title: title, date: current, latest: latest) { date = $0 }
        }
    }
}

enum PeriodDatePrecision: CaseIterable {
    case year, month, day

    var label: String {
        switch self {
        case .year: "Year"
        case .month: "Month"
        case .day: "Day"
        }
    }
}

/// A year, or a month of a year, in menus beside the title, as `MonthDayPicker` lays out its own.
private struct YearMonthPicker: View {
    let title: String
    let date: PeriodDate
    let latest: CalendarDay?
    let set: (PeriodDate) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        let first = date.firstDay
        layout {
            Text(title)
            if !large { Spacer() }
            layout {
                if case .month = date {
                    // Fixed, or the menu wraps the month name instead of taking room.
                    Picker("Month", selection: Binding(get: { first.month }, set: {
                        set(.month(year: first.year, month: $0))
                    })) {
                        ForEach(months(in: first.year), id: \.self) { Text(MonthDayPicker.months[$0 - 1]).tag($0) }
                    }
                    .fixedSize()
                }
                Picker("Year", selection: Binding(get: { first.year }, set: { set(date.inYear($0, latest: latest)) })) {
                    ForEach(years(around: first.year), id: \.self) { Text(String($0)).tag($0) }
                }
                .fixedSize()
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    /// Newest first, from 1900 to `latest`'s year, or ten years ahead with no `latest`, and always
    /// the year shown.
    private func years(around year: Int) -> [Int] {
        let top = latest?.year ?? CalendarDay(.now, in: .current).year + 10
        return Array((min(1900, year)...max(top, year)).reversed())
    }

    private func months(in year: Int) -> [Int] {
        guard let latest, year == latest.year else { return Array(1...12) }
        return Array(1...max(latest.month, date.firstDay.month))
    }
}

private extension PeriodDate {
    var precision: PeriodDatePrecision {
        switch self {
        case .year: .year
        case .month: .month
        case .day: .day
        }
    }

    /// The same date at another precision, from the first day of its period.
    func at(_ precision: PeriodDatePrecision) -> PeriodDate {
        let first = firstDay
        return switch precision {
        case .year: .year(first.year)
        case .month: .month(year: first.year, month: first.month)
        case .day: .day(year: first.year, month: first.month, day: first.day)
        }
    }

    /// The same year or month in `year`, moved back to `latest`'s month when it would be later.
    func inYear(_ year: Int, latest: CalendarDay?) -> PeriodDate {
        switch self {
        case .year: return .year(year)
        case .month(_, let month):
            guard let latest, year == latest.year else { return .month(year: year, month: month) }
            return .month(year: year, month: min(month, latest.month))
        case .day: return self
        }
    }
}
