/// The Meerkat releases whose data the app handles in different ways (ADR-0023). Meerkat reports no
/// version: `MeerkatClient.storedFieldSettings()` reads the release from the keys of `GET /users/me`.
enum MeerkatRelease: Int, Hashable, Sendable {
    /// 1.8.0, the oldest supported release, and any later one before 2.0.
    case v1 = 1
    /// 2.0.0 and later.
    case v2 = 2

    /// The contact fields that the release has, in Meerkat's order.
    var contactFields: [ContactField] {
        switch self {
        case .v1: ContactField.allCases.filter { $0 != .note }
        case .v2: ContactField.allCases.filter { $0 != .anniversary }
        }
    }

    /// What an account that never chose its fields shows: all but `role` and `work_information`.
    var defaultContactFields: [ContactField] {
        contactFields.filter { ![.role, .workInformation].contains($0) }
    }
}
