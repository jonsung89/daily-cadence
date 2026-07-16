import Foundation
import Testing
@testable import DailyCadence

/// Verifies the time-horizon cascade per spec §7.1. The cascade is the
/// reminder editor's "what notification offsets do I suggest by default"
/// helper — values it returns become the prefilled chip selection.
struct ReminderOffsetCascadeTests {

    /// Pinned anchor so test outcomes don't drift as the wall clock moves.
    /// Value is arbitrary; only the *delta* from `now` to `occurredAt` matters.
    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    @Test func lessThanADayAwayReturnsHourPlusAtTime() {
        let occurredAt = now.addingTimeInterval(60 * 60 * 12)  // 12 hours
        #expect(ReminderOffsetCascade.suggested(for: occurredAt, now: now) == [60, 0])
    }

    @Test func oneToSevenDaysAwayReturnsDayPlusHour() {
        let occurredAt = now.addingTimeInterval(60 * 60 * 24 * 3)  // 3 days
        #expect(ReminderOffsetCascade.suggested(for: occurredAt, now: now) == [1440, 60])
    }

    @Test func sevenToThirtyDaysAwayReturnsWeekPlusDayPlusHour() {
        let occurredAt = now.addingTimeInterval(60 * 60 * 24 * 14)  // 2 weeks
        #expect(ReminderOffsetCascade.suggested(for: occurredAt, now: now) == [10_080, 1440, 60])
    }

    @Test func moreThanThirtyDaysAwayReturnsMonthPlusWeekPlusDay() {
        let occurredAt = now.addingTimeInterval(60 * 60 * 24 * 60)  // 60 days
        #expect(ReminderOffsetCascade.suggested(for: occurredAt, now: now) == [43_200, 10_080, 1440])
    }

    @Test func boundaryAtExactly24HoursIsTheLongerBand() {
        // Cascade uses `< day` for the short band, so 24h-on-the-nose
        // crosses into the 1–7 day band. Ensures the band edge doesn't
        // produce a flicker between adjacent suggestions for events
        // sitting exactly on a boundary.
        let occurredAt = now.addingTimeInterval(60 * 60 * 24)
        #expect(ReminderOffsetCascade.suggested(for: occurredAt, now: now) == [1440, 60])
    }

    @Test func pastEventTreatedAsLessThanADayAway() {
        // The editor user can briefly drag the date picker into the past
        // before settling on a future moment. The cascade must fail soft
        // to the shortest band, not crash and not return a too-long lead.
        let occurredAt = now.addingTimeInterval(-3600)  // 1 hour ago
        #expect(ReminderOffsetCascade.suggested(for: occurredAt, now: now) == [60, 0])
    }
}
