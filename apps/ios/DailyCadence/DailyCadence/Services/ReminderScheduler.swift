import Foundation

/// Provider-agnostic reminder scheduling abstraction.
///
/// Phase 1 (Reminders v1, Chunk 2) ships `LocalReminderScheduler`, backed
/// by `UNUserNotificationCenter`. v1.1 adds a remote impl that registers
/// pending reminders with a Supabase Edge Function and delivers via APNs;
/// the protocol stays unchanged so the data model and callers don't move
/// when the impl swaps. Pattern mirrors `MediaStorage` in
/// `Services/MediaStorage.swift`.
///
/// Stable identifier scheme: `"reminder.{noteId}.{offsetMinutes}"`. The
/// scheduler removes-then-adds matching IDs on every refresh, so calling
/// `refreshAll()` twice produces the same OS state — important because
/// scheduler refresh fires from multiple sources (`scenePhase` active,
/// `significantTimeChange`, post-write hooks) and a debounced burst could
/// otherwise double-schedule.
protocol ReminderScheduler: Sendable {
    /// Re-syncs all currently-scheduled OS notifications to match the
    /// current set of reminder-eligible notes. Idempotent.
    ///
    /// Called on:
    /// - app launch (after auth + first sync)
    /// - `UIApplication.significantTimeChangeNotification` (midnight rollover)
    /// - `scenePhase == .active`
    /// - debounced post-write of any note insert / update / delete
    func refreshAll() async

    /// Drops all scheduled OS notifications for the given note. Used on
    /// delete or cancel; cheaper than a full `refreshAll()`.
    func cancel(noteId: UUID) async

    /// Lazy permission prompt. Called the first time the user toggles a
    /// notification offset. Returns `true` if reminders can fire (authorized
    /// / provisional / ephemeral), `false` if denied. Notes still save when
    /// permission is denied — they just don't fire.
    func requestPermissionIfNeeded() async -> Bool
}

/// Minimal projection of a reminder-eligible note. Carries only the fields
/// the scheduler needs (`fetchUpcomingReminders` selects exactly these
/// columns to keep the query payload small — full `MockNote`s carry media
/// refs, attributed body, backgrounds, etc., none of which the scheduler
/// reads).
struct ReminderCandidate: Sendable, Equatable {
    let noteId: UUID
    let title: String
    /// What the note says, under its title. `nil` when the title says it all.
    var message: String?
    let occurredAt: Date
    /// Minutes-before-`occurredAt` to fire. The note's
    /// `notification_offsets` column. Empty arrays don't reach the
    /// scheduler — the partial index `notes_notification_due_idx`
    /// excludes rows with `notification_offsets IS NULL`, and the
    /// repository fetches only that index's matching set.
    let notificationOffsets: [Int]
}

extension ReminderCandidate {
    /// What the notification says. Without a title, the first words stand in
    /// for it and the whole text goes below, since a long one is cut off there.
    static func words(title: String, body: [TextBlock]) -> (title: String, message: String?) {
        let text = body.compactMap { $0.text?.trimmed.text }.filter { !$0.isEmpty }.joined(separator: "\n")
        var title = title.isEmpty ? body.firstWords : title
        // The lock screen cuts a title off around here. A shorter one leaves
        // the whole text for the message.
        if title == text, title.count > 30 {
            let start = title.prefix(30)
            title = start[..<(start.lastIndex(of: " ") ?? start.endIndex)] + "…"
        }
        // More than the lock screen has room for, even opened up.
        return (title, text.isEmpty || text == title ? nil : text.count > 400 ? text.prefix(400) + "…" : text)
    }
}
