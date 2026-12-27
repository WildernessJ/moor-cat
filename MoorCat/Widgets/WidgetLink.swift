import Foundation

/// Where a tap on a widget goes. WidgetKit gives the URL to the app that holds the widget, so the
/// scheme is registered nowhere and no other app can open one.
enum WidgetLink: Hashable, Sendable {
    case reminders, birthdays
    case contact(ContactID)

    var url: URL {
        let place = switch self {
        case .reminders: "reminders"
        case .birthdays: "birthdays"
        case .contact(let id): "contact/\(id.rawValue)"
        }
        return URL(string: "moorcat-widget://\(place)")!
    }

    /// Nil for anything that `url` does not make.
    init?(_ url: URL) {
        let link: WidgetLink
        switch url.host() {
        case "reminders": link = .reminders
        case "birthdays": link = .birthdays
        case "contact":
            guard let id = UInt(url.lastPathComponent) else { return nil }
            link = .contact(ContactID(rawValue: id))
        default: return nil
        }
        guard link.url.absoluteString == url.absoluteString else { return nil }
        self = link
    }
}
