import SwiftUI

@main
struct MoorCatApp: App {
    @State private var model = AppModel(snapshotFolder: SnapshotFile.defaultFolder, widgets: .live)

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
