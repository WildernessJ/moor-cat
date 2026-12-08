import Foundation
import Testing
@testable import MoorCat

@Suite struct MapsAppTests {
    @Test func withNoOtherMapsAppOnlyAppleMapsIsOffered() {
        let none = InstalledMaps(canOpen: { _ in false })
        #expect(none.choices == [.apple])
        #expect(none.footer == "Install Google Maps or Waze to open addresses there.")
    }

    @Test func offersOnlyTheInstalledApps() {
        let waze = InstalledMaps(canOpen: { $0.scheme == "waze" })
        #expect(waze.choices == [.apple, .waze])
        #expect(waze.footer == "If the app isn't installed, Apple Maps opens.")
        let both = InstalledMaps(canOpen: { _ in true })
        #expect(both.choices == [.apple, .google, .waze])
    }

    @Test func aDeletedAppFallsBackToAppleMaps() {
        let google = InstalledMaps(canOpen: { $0.scheme == "comgooglemaps" })
        #expect(google.effective(.google) == .google)
        #expect(google.effective(.waze) == .apple)
        #expect(InstalledMaps.appleOnly.effective(.google) == .apple)
    }

    @Test(arguments: MapsApp.allCases)
    func theOpenedAppIsAlwaysOneOfTheChoices(_ chosen: MapsApp) {
        let installs: [InstalledMaps] = [.appleOnly, InstalledMaps(canOpen: { $0.scheme == "waze" }),
                                         InstalledMaps(canOpen: { _ in true })]
        for installed in installs {
            #expect(installed.choices.contains(installed.effective(chosen)))
        }
    }

    /// canOpenURL answers false for a scheme the Info.plist doesn't list, so a missing entry hides
    /// an installed app from the picker. The tests run hosted in the app, so Bundle.main is MoorCat.
    @Test func infoPlistListsEveryProbedScheme() {
        let declared = Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String] ?? []
        #expect(Set(declared) == Set(MapsApp.allCases.compactMap(\.scheme)))
    }
}
