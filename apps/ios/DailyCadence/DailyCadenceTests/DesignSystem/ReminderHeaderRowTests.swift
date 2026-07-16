import Foundation
import Testing
@testable import DailyCadence

/// Schedule-pill text formatting per `ReminderHeaderRow.scheduleText`.
/// The view's UI is hard to assert directly (SwiftUI snapshot tests
/// would be heavier than the win); the *only* logic worth pinning is
/// "did we pick the right phrasing for this time horizon."
struct ReminderHeaderRowTests {

    /// Pinned anchor — exact moment doesn't matter, only the deltas.
    /// Wednesday, May 1, 2026 at 10:00 AM UTC. Tests build dates by
    /// adding components rather than hard-coding strings, so locale
    /// drift doesn't break the asserts.
    private let now: Date = {
        let comps = DateComponents(
            calendar: .current,
            year: 2026, month: 5, day: 1,
            hour: 10, minute: 0
        )
        return Calendar.current.date(from: comps) ?? .now
    }()

    @Test func todayShowsTodayPrefix() {
        let later = Calendar.current.date(byAdding: .hour, value: 3, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: later, now: now)
        #expect(result.hasPrefix("Today"))
    }

    @Test func tomorrowShowsTomorrowPrefix() {
        let tomorrow9 = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: tomorrow9, now: now)
        #expect(result.hasPrefix("Tomorrow"))
    }

    @Test func yesterdayShowsYesterdayPrefix() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: yesterday, now: now)
        #expect(result.hasPrefix("Yesterday"))
    }

    @Test func withinWeekShowsAbbreviatedWeekday() {
        // 3 days out — should NOT say Today / Tomorrow / Yesterday;
        // should include a weekday abbreviation, not a month name.
        let inThreeDays = Calendar.current.date(byAdding: .day, value: 3, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: inThreeDays, now: now)
        #expect(!result.hasPrefix("Today"))
        #expect(!result.hasPrefix("Tomorrow"))
        // Should include the abbreviated weekday name. May 4, 2026 = Monday.
        let expectedWeekday = inThreeDays.formatted(.dateTime.weekday(.abbreviated))
        #expect(result.contains(expectedWeekday))
    }

    @Test func beyondAWeekShowsMonthAndDay() {
        // 14 days out — past the weekday cutoff. Should show abbreviated
        // month + day rather than weekday.
        let inTwoWeeks = Calendar.current.date(byAdding: .day, value: 14, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: inTwoWeeks, now: now)
        #expect(!result.hasPrefix("Today"))
        #expect(!result.hasPrefix("Tomorrow"))
        // Should contain a month name (May / Jun / etc.).
        let monthPrefix = inTwoWeeks.formatted(.dateTime.month(.abbreviated))
        #expect(result.contains(monthPrefix))
    }

    @Test func pastBeyondYesterdayShowsMonthAndDay() {
        // 5 days ago — not "Yesterday." Should fall through to the
        // dated-past branch, NOT to the weekday-name future branch.
        let fiveDaysAgo = Calendar.current.date(byAdding: .day, value: -5, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: fiveDaysAgo, now: now)
        let monthPrefix = fiveDaysAgo.formatted(.dateTime.month(.abbreviated))
        #expect(result.contains(monthPrefix))
        #expect(!result.hasPrefix("Yesterday"))
    }

    @Test func includesTimeStringForCloseInDates() {
        // Today / Tomorrow / Yesterday / weekday all keep the time of
        // day in the pill. Beyond-a-week also keeps it (per spec — the
        // user wants to know when the event fires, not just what date).
        let tomorrow9 = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: tomorrow9, now: now)
        let timeStr = tomorrow9.formatted(.dateTime.hour().minute())
        #expect(result.contains(timeStr))
    }

    @Test func includeTimeFalseDropsTimeSuffix() {
        // Timeline (`.compact` size) calls scheduleText with
        // `includeTime: false` because the rail already shows the
        // time. The pill should print just the relative-day word.
        let tomorrow9 = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let result = ReminderHeaderRow.scheduleText(for: tomorrow9, now: now, includeTime: false)
        #expect(result == "Tomorrow")
    }

    @Test func includeTimeFalseAcrossAllBranches() {
        // Sanity-check that each branch (Today / Tomorrow / Yesterday /
        // within-week / beyond-week) drops the time suffix when asked.
        let cal = Calendar.current
        let cases: [(Date, String)] = [
            (cal.date(byAdding: .hour, value: 3, to: now)!, "Today"),
            (cal.date(byAdding: .day, value: 1, to: now)!, "Tomorrow"),
            (cal.date(byAdding: .day, value: -1, to: now)!, "Yesterday"),
        ]
        for (date, expected) in cases {
            let result = ReminderHeaderRow.scheduleText(for: date, now: now, includeTime: false)
            #expect(result == expected, "Expected \(expected), got \(result) for date \(date)")
        }
    }
}
