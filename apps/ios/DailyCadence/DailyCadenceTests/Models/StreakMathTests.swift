import Foundation
import Testing
@testable import DailyCadence

/// Streak rules for the dashboard. Fixed `today` injected everywhere —
/// no wall-clock reads (Reminders v1 postmortem rule).
struct StreakMathTests {

    private let cal = Calendar.current

    private var today: Date {
        cal.date(from: DateComponents(year: 2026, month: 7, day: 22, hour: 12))!
    }

    private func day(_ offset: Int) -> Date {
        cal.startOfDay(for: cal.date(byAdding: .day, value: offset, to: today)!)
    }

    @Test func consecutiveDaysCount() {
        let days: Set<Date> = [day(0), day(-1), day(-2)]
        #expect(StreakMath.currentStreak(activeDays: days, today: today) == 3)
    }

    @Test func gapBreaksStreak() {
        let days: Set<Date> = [day(0), day(-1), day(-3), day(-4)]
        #expect(StreakMath.currentStreak(activeDays: days, today: today) == 2)
    }

    @Test func todayUnloggedGraceCountsFromYesterday() {
        let days: Set<Date> = [day(-1), day(-2), day(-3)]
        #expect(StreakMath.currentStreak(activeDays: days, today: today) == 3)
        #expect(StreakMath.todayPending(activeDays: days, today: today))
    }

    @Test func twoDayGapZeroesStreak() {
        let days: Set<Date> = [day(-2), day(-3)]
        #expect(StreakMath.currentStreak(activeDays: days, today: today) == 0)
        #expect(!StreakMath.todayPending(activeDays: days, today: today))
    }

    @Test func emptyIsZero() {
        #expect(StreakMath.currentStreak(activeDays: [], today: today) == 0)
        #expect(!StreakMath.todayPending(activeDays: [], today: today))
    }

    @Test func todayLoggedIsNotPending() {
        let days: Set<Date> = [day(0), day(-1)]
        #expect(!StreakMath.todayPending(activeDays: days, today: today))
    }

    @Test func nonNormalizedInputsStillMatch() {
        // Active days arrive as arbitrary times-of-day; streak math
        // must normalize before comparing.
        let noonYesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let days: Set<Date> = [today, noonYesterday]
        #expect(StreakMath.currentStreak(activeDays: days, today: today) == 2)
    }
}
