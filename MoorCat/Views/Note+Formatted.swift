import Foundation

extension Note {
    /// The day Meerkat's web UI shows for the note. It saves a picked day as midnight UTC and
    /// shows the UTC day of whatever instant it holds, so a local day would read a day early
    /// west of UTC.
    var formattedDay: String { date.formatted(Self.utcDay) }

    private static let utcDay: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month(.wide).year()
        style.timeZone = .gmt
        return style
    }()
}
