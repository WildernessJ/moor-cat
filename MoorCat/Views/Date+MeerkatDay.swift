import Foundation

extension Date {
    /// The day Meerkat's web UI shows for a note, activity or reminder date. It saves a picked day as
    /// midnight UTC and shows the UTC day of whatever instant it holds, so a local day would read
    /// a day early west of UTC.
    var formattedMeerkatDay: String { formatted(Self.utcDay) }

    private static let utcDay: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month(.wide).year()
        style.timeZone = .gmt
        return style
    }()
}

extension Activity {
    /// The day, or "first – last" when it goes over several days.
    var formattedDays: String {
        [date, endDate].compactMap(\.self).map(\.formattedMeerkatDay).joined(separator: " – ")
    }
}
