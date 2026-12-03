import SwiftUI

@main
struct MoorCatApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            // Unit tests run inside this app; a session left in the simulator's Keychain
            // must not send them to a real server.
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                RootView().environment(model)
            }
        }
    }
}
