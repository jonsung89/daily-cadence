import Foundation
import OSLog
import UserNotifications

/// `UNUserNotificationCenter`-backed `ReminderScheduler` impl. Phase 1 ships
/// this; v1.1 will add a remote APNs impl alongside.
///
/// **iOS pending-notification cap.** Each app can register at most ~64
/// pending local notifications across the whole surface. A user with 64
/// reminders × 3 offsets each = 192 requests would overflow. We register
/// only the next `pendingCap` (32) future occurrences sorted by fire date,
/// re-registering on every `refreshAll()`. The cap leaves headroom for
/// other future local-notification use cases (haven't-logged-in nudges
/// etc.) without bumping into iOS's per-app ceiling. In practice a Phase
/// 1 user is far below this floor.
///
/// **Timezone correctness.** Triggers use `UNCalendarNotificationTrigger`
/// with `DateComponents` resolved in `Calendar.current` — fires at the
/// wall-clock target regardless of suspension / DST shifts.
/// `UNTimeIntervalNotificationTrigger` would drift across either.
///
/// **`@MainActor` class, not an `actor`** (Swift 6 debt cleanup,
/// 2026-07-22). Every caller is MainActor (views, TimelineStore,
/// RootView), and the module's MainActor default isolation made the
/// old actor's inferred-MainActor init unable to write actor storage
/// under Swift 6 rules. MainActor confinement gives the same
/// serialization the actor did; `UNUserNotificationCenter` itself is
/// thread-safe.
@MainActor
final class LocalReminderScheduler: ReminderScheduler {
    static let shared = LocalReminderScheduler()

    /// The maximum number of pending notification requests the scheduler
    /// will register at once. iOS's per-app cap is ~64; we use 32 to
    /// leave headroom for future non-reminder notifications.
    /// `nonisolated` — plain constant, read from actor + test contexts.
    nonisolated static let pendingCap = 32

    /// Identifier prefix for every reminder request the scheduler owns.
    /// `refreshAll()` removes only IDs starting with this prefix, so any
    /// future non-reminder notifications (haven't-logged-in nudges, etc.)
    /// stay untouched.
    nonisolated static let identifierPrefix = "reminder."

    private let center: UNUserNotificationCenter
    private let repository: NotesRepository
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "LocalReminderScheduler")

    /// Pending debounce task for post-write refreshes. Cancelled and
    /// replaced when another refresh request arrives within the window.
    /// Multiple writes in quick succession (e.g., bulk import) collapse
    /// into one OS-level reschedule.
    private var debounceTask: Task<Void, Never>?

    /// Default debounce window for post-write refreshes (200 ms per
    /// spec §4.5). Exposed for tests to tighten if needed.
    nonisolated static let debounceMillis: UInt64 = 200

    /// Counts refreshes and cancels, so one that was overtaken while waiting
    /// can stop instead of re-adding what the newer one removed.
    private var generation = 0

    init(
        center: UNUserNotificationCenter = .current(),
        repository: NotesRepository? = nil
    ) {
        self.center = center
        self.repository = repository ?? .shared
    }

    // MARK: - ReminderScheduler

    func refreshAll() async {
        guard let userId = AuthStore.shared.currentUserId else {
            log.debug("refreshAll: no user, skipping")
            return
        }
        guard await isAuthorized() else {
            log.debug("refreshAll: not authorized, skipping")
            return
        }
        generation += 1
        let current = generation

        var saved: [ReminderCandidate]?
        do {
            saved = try await repository.fetchUpcomingReminders(userId: userId)
        } catch {
            log.error("refreshAll fetch failed: \(error.localizedDescription)")
        }
        // Another refresh, a cancel or a sign-out happened during the fetch.
        guard current == generation else { return }

        // A note that hasn't been sent yet is newer here than on the server.
        let store = TimelineStore.shared
        let unsent = store.unsentReminders
        let requests = Self.computeRequests(
            from: (saved ?? []).filter { !store.unsentNoteIds.contains($0.noteId) } + unsent,
            cap: Self.pendingCap,
            now: .now
        )

        // Offline there's no full list to compare with, so nothing is
        // removed; unsent reminders still get scheduled below.
        if saved != nil {
            let wanted = Set(requests.map(\.identifier))
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            guard current == generation else { return }
            // Only our own (by prefix), and only what's no longer wanted.
            // `add` replaces the rest in place.
            center.removePendingNotificationRequests(withIdentifiers: pending.filter {
                $0.hasPrefix(Self.identifierPrefix) && !wanted.contains($0)
            })
        }

        guard current == generation else { return }
        await ChallengeReminderScheduler.makeRoom(for: requests)
        for request in requests {
            guard current == generation else { return }
            do {
                try await center.add(request)
            } catch {
                log.error("Failed to schedule \(request.identifier): \(error.localizedDescription)")
            }
        }

        log.info("refreshAll registered \(requests.count) reminders for user \(userId)")
    }

    func cancel(noteId: UUID) async {
        generation += 1  // a refresh already running may still have this note
        await removePending(prefix: Self.identifier(for: noteId))
    }

    /// Clears every reminder, scheduled or already on the lock screen. For
    /// sign-out: the titles belong to the person who just left.
    func cancelAll() async {
        generation += 1
        debounceTask?.cancel()
        await removePending(prefix: Self.identifierPrefix)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        center.removeDeliveredNotifications(
            withIdentifiers: delivered.filter { $0.hasPrefix(Self.identifierPrefix) }
        )
    }

    private func removePending(prefix: String) async {
        let matching = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: matching)
        log.debug("Removed \(matching.count) pending request(s)")
    }

    func requestPermissionIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                log.error("requestAuthorization failed: \(error.localizedDescription)")
                return false
            }
        @unknown default:
            return false
        }
    }

    // MARK: - Debounced refresh (post-write hook)

    /// Schedule a refresh after the debounce window. Called from
    /// `TimelineStore` after every note insert / update / delete so a
    /// burst of writes collapses into a single reschedule pass.
    func scheduleDebouncedRefresh() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: Self.debounceMillis * 1_000_000)
            if Task.isCancelled { return }
            await self.refreshAll()
        }
    }

    // MARK: - Pure logic (testable without UNUserNotificationCenter)

    /// Builds the next `cap` notification requests from the candidate set,
    /// sorted by fire date ascending. Pure: no I/O, no actor state. Tests
    /// pin `now` to verify the cap policy and identifier shape across
    /// timezones / DST without touching the OS notification center.
    nonisolated static func computeRequests(
        from candidates: [ReminderCandidate],
        cap: Int,
        now: Date
    ) -> [UNNotificationRequest] {
        struct PendingFire {
            let identifier: String
            let title: String
            let message: String?
            let fireDate: Date
            let noteId: UUID
            let occurredAt: Date
            let offsetMinutes: Int
        }

        let cal = Calendar.current
        let allFires: [PendingFire] = candidates.flatMap { candidate -> [PendingFire] in
            candidate.notificationOffsets.compactMap { offsetMinutes -> PendingFire? in
                guard let fireDate = cal.date(
                    byAdding: .minute,
                    value: -offsetMinutes,
                    to: candidate.occurredAt
                ), fireDate > now else { return nil }
                return PendingFire(
                    identifier: identifier(for: candidate.noteId, offsetMinutes: offsetMinutes),
                    title: candidate.title.isEmpty ? "Reminder" : candidate.title,
                    message: candidate.message,
                    fireDate: fireDate,
                    noteId: candidate.noteId,
                    occurredAt: candidate.occurredAt,
                    offsetMinutes: offsetMinutes
                )
            }
        }

        let limited = allFires
            .sorted { $0.fireDate < $1.fireDate }
            .prefix(cap)

        return limited.map { fire in
            let content = UNMutableNotificationContent()
            content.title = fire.title
            // Subtitle = which cascade alert just fired, framed as
            // distance to the event ("Tomorrow" / "In 1 hour" / "Now").
            // Lets the user distinguish "1 day before" from "1 hour
            // before" from "at time" without thinking — three
            // identical-looking alerts for the same note become three
            // distinct ones.
            content.subtitle = Self.leadTimeLabel(forOffsetMinutes: fire.offsetMinutes)
            if let message = fire.message { content.body = message }
            content.sound = .default
            content.userInfo = [
                "noteId": fire.noteId.uuidString.lowercased(),
                "occurredAt": fire.occurredAt.timeIntervalSince1970,
            ]
            // Thread per note collapses multiple alerts for the same
            // reminder into a single expandable group in iOS's
            // notification center, while different notes stay separate.
            content.threadIdentifier = "reminder.\(fire.noteId.uuidString.lowercased())"

            let components = cal.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: fire.fireDate
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)

            return UNNotificationRequest(
                identifier: fire.identifier,
                content: content,
                trigger: trigger
            )
        }
    }

    /// User-facing label for a notification's subtitle, framing the
    /// offset as "how far away the event is from this moment." A
    /// `60`-minute lead means the notification fires 60 minutes
    /// before the event — at fire time, the event is 1 hour away,
    /// so the subtitle reads "In 1 hour."
    ///
    /// `nonisolated` so it can be called from `computeRequests`
    /// (also nonisolated). Pure / static for testability.
    nonisolated static func leadTimeLabel(forOffsetMinutes offsetMinutes: Int) -> String {
        switch offsetMinutes {
        case 0:       return "Now"
        case 15:      return "In 15 minutes"
        case 60:      return "In 1 hour"
        case 1440:    return "Tomorrow"
        case 10_080:  return "Next week"
        case 43_200:  return "Next month"
        default:
            // Fallback for non-preset offsets (custom values via
            // future "Every N min" UI). Renders in whichever unit
            // reads cleanest.
            if offsetMinutes < 60 {
                return "In \(offsetMinutes) minutes"
            }
            if offsetMinutes < 1440 {
                let hours = offsetMinutes / 60
                return "In \(hours) hour\(hours == 1 ? "" : "s")"
            }
            let days = offsetMinutes / 1440
            return "In \(days) day\(days == 1 ? "" : "s")"
        }
    }

    /// Stable identifier for a given (note, offset) pair. Same input →
    /// same output, so `refreshAll()` re-registering already-pending
    /// requests is a no-op (`removePendingNotificationRequests` followed
    /// by `add` with the same id reproduces identical OS state).
    nonisolated static func identifier(for noteId: UUID, offsetMinutes: Int) -> String {
        "\(identifierPrefix)\(noteId.uuidString.lowercased()).\(offsetMinutes)"
    }

    /// Identifier prefix for a given note (any offset). `cancel(noteId:)`
    /// removes everything that starts with this.
    nonisolated static func identifier(for noteId: UUID) -> String {
        "\(identifierPrefix)\(noteId.uuidString.lowercased())."
    }

    // MARK: - Private

    private func isAuthorized() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }
}
