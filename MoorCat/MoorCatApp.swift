import SwiftUI

@main
struct MoorCatApp: App {
    @State private var model = AppModel()

    // A session the live UI test left in the simulator's Keychain would otherwise send the
    // unit tests' host app to a real server.
    private static let isHostingUnitTests =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if !Self.isHostingUnitTests {
                RootView().environment(model)
            }
        }
    }
}
