import SwiftUI
import UIKit

extension View {
    /// Keeps `today` the user's current date. The notification is posted at midnight and on a
    /// time zone change, and queued while the app is suspended.
    func tracksToday(_ today: Binding<CalendarDay>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today.wrappedValue = CalendarDay(.now, in: .current)
        }
    }
}
