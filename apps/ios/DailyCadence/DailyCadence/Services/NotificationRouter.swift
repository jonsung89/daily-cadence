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

    /// Set by `NotificationDelegate.didReceive` on a tap; observed
    /// + cleared by `RootView`. UUID matches the note's id (and the
    /// stable scheduler-identifier `"reminder.{noteId}.{offsetMinutes}"`).
    var pendingTappedNoteId: UUID?

    private init() {}
}
