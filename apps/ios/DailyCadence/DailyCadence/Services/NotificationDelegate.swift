import Foundation
import OSLog
import UserNotifications

/// Foreground-presentation + tap-handling for reminder notifications.
///
/// **Phase 1 (Chunk 2)** wires the delegate so foreground deliveries still
/// banner + sound (default behavior would silently deliver), and notification
/// taps propagate the carried `noteId` for future routing. The actual
/// deep-link-to-editor lands in Chunk 3 / 5 alongside reminder editor UI —
/// for now the tap brings the app to foreground (iOS does this anyway) and
/// the noteId is logged. The protocol surface is in place so future chunks
/// only have to wire the navigation.
///
/// Set as `UNUserNotificationCenter.current().delegate` in
/// `DailyCadenceApp.init`. Singleton because the delegate slot is global —
/// multiple instances would race for ownership.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "NotificationDelegate")

    private override init() { super.init() }

    /// Called when a notification arrives while the app is foreground. The
    /// default behavior is silent in-app delivery — we want the system
    /// banner + sound so the user sees their reminder fire even with the
    /// app open. iOS Mail / Apple Calendar do the same for their own
    /// notifications.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    /// Called when the user taps a delivered notification. Hands the
    /// note's id off to `NotificationRouter`, which `RootView`
    /// observes and uses to switch the Today tab to the note's day.
    /// iOS brings the app to foreground regardless; this layer adds
    /// the in-app navigation.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if let raw = userInfo["noteId"] as? String, let noteId = UUID(uuidString: raw) {
            let occurredAt = (userInfo["occurredAt"] as? Double).map(Date.init(timeIntervalSince1970:))
            log.info("Notification tapped: noteId=\(raw, privacy: .public)")
            Task { @MainActor in
                NotificationRouter.shared.pendingTap = .init(noteId: noteId, occurredAt: occurredAt)
            }
        }
        if let goalId = (userInfo["goalId"] as? String).flatMap(UUID.init(uuidString:)) {
            Task { @MainActor in NotificationRouter.shared.pendingGoalId = goalId }
        }
        if let id = (userInfo["challengeId"] as? String).flatMap(UUID.init(uuidString:)) {
            Task { @MainActor in NotificationRouter.shared.pendingChallengeId = id }
        }
        completionHandler()
    }
}
