/// How the contact page shows notes and activities. The raw values are stored in UserDefaults:
/// never rename one.
enum ContactHistoryLayout: String, Sendable {
    case separate, timeline
}
