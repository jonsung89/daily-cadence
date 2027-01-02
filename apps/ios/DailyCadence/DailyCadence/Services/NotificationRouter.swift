import Foundation
import Observation

/// Routing surface for tapped reminder notifications.
///
/// When the user taps a delivered reminder banner, iOS hands us the
/// note's id via `UNNotificationResponse.notification.request.content.userInfo`.
/// `NotificationDelegate` writes that id here; `RootView` observes
/// and routes to the Today tab + the note's day. Cleared once
/// consumed so the same notification doesn't trigger repeated routes
/// across re-renders.
///
/// **Singleton** because the routing surface is global (one
/// notification system per device, one root view per app), and the
/// `NotificationDelegate` is a separate `NSObject` that needs a
/// stable hand-off point.
@Observable
@MainActor
final class NotificationRouter {
    static let shared = NotificationRouter()

    struct Tap: Equatable {
        let noteId: UUID
        /// When the reminder's event takes place. Carried in the notification
        /// so the right day opens even when the note isn't loaded yet, which
        /// is always the case when the tap launches the app.
        let occurredAt: Date?
    }

    /// Set by `NotificationDelegate.didReceive` on a tap; observed
    /// + cleared by `RootView`.
    var pendingTap: Tap?

    /// A goal's reminder was tapped. Same path as `pendingTap`.
    var pendingGoalId: UUID?
    var pendingChallengeId: UUID?

    private init() {}
}
