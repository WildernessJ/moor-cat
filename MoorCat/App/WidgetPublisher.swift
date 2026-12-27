import Foundation
import OSLog
import WidgetKit

/// The one writer of the widgets' digest. `AppModel` calls it on each snapshot change. It never
/// suspends, so no write is left to land after a sign-out. A failure is logged and changes nothing
/// in the app.
@MainActor
final class WidgetPublisher {
    private let store: WidgetDigestStore
    private let reload: @MainActor () -> Void
    /// What this session wrote last. Nil after a launch, so each launch writes once and repairs a
    /// damaged file.
    private var published: WidgetDigest?
    private static let log = Logger(subsystem: "org.holdy.moorcat", category: "widgets")

    init(store: WidgetDigestStore, reload: @escaping @MainActor () -> Void) {
        self.store = store
        self.reload = reload
    }

    /// Nil when this build has no App Group.
    static let live = WidgetDigestStore.shared.map { store in
        WidgetPublisher(store: store) { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Does nothing when the digest is the one already written: a batch of thumbnails or a new note
    /// must not cost a reload.
    func publish(_ snapshot: Snapshot, for credentials: Credentials) {
        let digest = WidgetDigest(snapshot)
        guard digest != published else { return }
        do {
            try store.write(digest, key: credentials.derivedKey(info: "moorcat.widgets.v1"))
            published = digest
            reload()
        } catch {
            Self.log(error, "Widget digest not written")
        }
    }

    /// For a sign-out or another account.
    func clear() {
        published = nil
        do {
            try store.erase()
        } catch {
            Self.log(error, "Widget key not deleted")
        }
        reload()
    }

    private static func log(_ error: any Error, _ what: StaticString) {
        let error = error as NSError
        log.error("\(what, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)")
    }
}
