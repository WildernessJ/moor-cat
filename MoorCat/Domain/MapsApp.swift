import Foundation

/// A maps app an address can open in, in the picker's order. The raw values are stored in
/// UserDefaults: never rename one.
enum MapsApp: String, CaseIterable, Hashable, Sendable {
    case apple, google, waze

    var name: String {
        switch self {
        case .apple: "Apple Maps"
        case .google: "Google Maps"
        case .waze: "Waze"
        }
    }

    /// Probed with canOpenURL, so each must be in LSApplicationQueriesSchemes. Nil for Apple Maps:
    /// its https link always opens, in the Maps website when the app is deleted.
    var scheme: String? {
        switch self {
        case .apple: nil
        case .google: "comgooglemaps"
        case .waze: "waze"
        }
    }

    /// Google documents `comgooglemaps://?q=`. Waze documents `waze://` for when the app is known
    /// to be installed, which `InstalledMaps` ensures.
    func url(for address: String) -> URL? {
        guard let query = address.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
        return URL(string: scheme.map { "\($0)://?q=\(query)" } ?? "https://maps.apple.com/?q=\(query)")
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

/// Which maps apps this phone can open, and every rule that follows from that. Apple Maps is
/// always available.
struct InstalledMaps: Equatable, Sendable {
    private let thirdParty: Set<MapsApp>

    static let appleOnly = InstalledMaps(canOpen: { _ in false })

    init(canOpen: (URL) -> Bool) {
        thirdParty = Set(MapsApp.allCases.filter { app in
            app.scheme.flatMap { URL(string: "\($0)://") }.map(canOpen) ?? false
        })
    }

    var choices: [MapsApp] {
        MapsApp.allCases.filter { $0 == .apple || thirdParty.contains($0) }
    }

    /// The app a tap opens, always one of `choices`. The stored choice is never rewritten, so
    /// reinstalling the app brings it back.
    func effective(_ chosen: MapsApp) -> MapsApp {
        choices.contains(chosen) ? chosen : .apple
    }

    var footer: String {
        if thirdParty.isEmpty {
            let names = MapsApp.allCases.filter { $0.scheme != nil }.map(\.name)
            return "Install \(names.formatted(.list(type: .or))) to open addresses there."
        }
        return "If the app isn't installed, Apple Maps opens."
    }
}
