import SwiftUI

@main
struct MoorCatApp: App {
    @State private var model = AppModel()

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
