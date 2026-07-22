import Foundation

/// Logging-streak math for the Progress dashboard. Pure — takes the
/// set of active days and an explicit `today` so tests pin behavior
/// on fixed dates (inject-`now` rule).
enum StreakMath {

    /// Consecutive days with at least one note, counting back from
    /// `today`. **Grace rule:** if today has no note yet, the streak
    /// counts back from yesterday instead of reading 0 mid-morning —
    /// today isn't over; the user hasn't "broken" anything yet
    /// (Duolingo/Apple Fitness convention).
    static func currentStreak(
        activeDays: Set<Date>,
        today: Date,
        calendar: Calendar = .current
    ) -> Int {
        let normalized = Set(activeDays.map { calendar.startOfDay(for: $0) })
        let todayStart = calendar.startOfDay(for: today)

        var cursor = todayStart
        if !normalized.contains(todayStart) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
                  normalized.contains(yesterday)
            else { return 0 }
            cursor = yesterday
        }

        var streak = 0
        while normalized.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    /// True when the streak is alive but today hasn't been logged yet —
    /// drives the "log today to keep it" nudge.
    static func todayPending(
        activeDays: Set<Date>,
        today: Date,
        calendar: Calendar = .current
    ) -> Bool {
        let normalized = Set(activeDays.map { calendar.startOfDay(for: $0) })
        let todayStart = calendar.startOfDay(for: today)
        guard !normalized.contains(todayStart) else { return false }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart) else { return false }
        return normalized.contains(yesterday)
    }
}
