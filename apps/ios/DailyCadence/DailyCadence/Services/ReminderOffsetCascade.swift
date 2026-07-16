import Foundation

/// Computes the suggested set of notification-offset chips for a given
/// future event date. Per spec §7.1 — "time-horizon cascade":
///
///     event is …          suggested offsets (minutes-before)
///     ─────────────────   ─────────────────────────────────────
///     < 24 hours          1 hour + at time            [60, 0]
///     1–7 days            1 day + 1 hour              [1440, 60]
///     7–30 days           1 week + 1 day + 1 hour     [10080, 1440, 60]
///     > 30 days           1 month + 1 week + 1 day    [43200, 10080, 1440]
///
/// The reminder editor calls this on schedule-changes to seed the chip
/// selection — until the user manually toggles a chip, schedule changes
/// re-suggest from this table. After a manual toggle the user's intent
/// is sticky (the editor stops re-suggesting for that note).
///
/// **Why a cascade, not a single default?** iOS Reminders' bare "at time"
/// default silently fails the most common use case (you get pinged when
/// you should already be there). Apple Calendar / Things / Notion default
/// to longer leads for events further out — we mirror that pattern.
enum ReminderOffsetCascade {
    /// One day in minutes.
    static let day = 60 * 24
    /// One week in minutes.
    static let week = day * 7
    /// One month — using 30 days as the conventional definition (matches
    /// Apple Calendar's "1 month before" alarm offset). Calendar months
    /// vary; 30 days is the user-mental-model approximation.
    static let month = day * 30

    /// Returns the suggested offset chips (in minutes-before) for an event
    /// at `occurredAt`. `now` is parameterized so tests can pin the clock.
    static func suggested(for occurredAt: Date, now: Date = .now) -> [Int] {
        let minutesAway = Int(occurredAt.timeIntervalSince(now) / 60)

        // Guard: events in the past or "now or before" get the same
        // floor as the < 24h band. The editor shouldn't normally pass
        // a past date, but a user dragging the picker backward could
        // briefly land here.
        if minutesAway < day {
            return [60, 0]
        }
        if minutesAway < week {
            return [day, 60]
        }
        if minutesAway < month {
            return [week, day, 60]
        }
        return [month, week, day]
    }
}
