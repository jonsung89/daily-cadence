import Foundation
import Testing
@testable import DailyCadence

/// Recurrence-spawn coverage — the pure parts of "what does the next
/// occurrence look like" without touching `TimelineStore` (which has
/// `AuthStore` / `NotesRepository` deps that aren't unit-testable
/// without a mock layer we don't have yet).
@MainActor
struct RecurrenceSpawnTests {

    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    private func reminder(
        rule: RepeatRule?,
        occurredAt: Date,
        completed: Date? = nil
    ) -> MockNote {
        MockNote(
            id: UUID(),
            occurredAt: occurredAt,
            type: .appointment,
            content: .text(title: "Dental cleaning", body: []),
            notificationOffsets: [60, 0],
            repeatRule: rule,
            tags: ["dental", "dr-park"],
            completedAt: completed,
            cancelledAt: nil,
            recurredFromId: nil
        )
    }

    // MARK: - RepeatRule.nextOccurrence

    @Test func dailyRuleAdvancesByOneDay() {
        let rule = RepeatRule(kind: .daily)
        let next = rule.nextOccurrence(after: now)
        let delta = next.timeIntervalSince(now)
        #expect(delta == 86_400)
    }

    @Test func weeklyRuleAdvancesByOneWeek() {
        let rule = RepeatRule(kind: .weekly)
        let next = rule.nextOccurrence(after: now)
        let delta = next.timeIntervalSince(now)
        #expect(delta == 86_400 * 7)
    }

    @Test func yearlyRuleAdvancesByOneYear() {
        let rule = RepeatRule(kind: .yearly)
        let next = rule.nextOccurrence(after: now)
        let cal = Calendar.current
        let nowYear = cal.component(.year, from: now)
        let nextYear = cal.component(.year, from: next)
        #expect(nextYear == nowYear + 1)
    }

    @Test func intervalDaysHonorsTheCount() {
        // 90 days from Dec 2025 lands across the spring-forward DST
        // transition, so a strict `86_400 × 90` seconds check would
        // fail by an hour. The calendar-aware day diff is what we
        // actually care about.
        let rule = RepeatRule(kind: .intervalDays, interval: 90)
        let next = rule.nextOccurrence(after: now)
        let cal = Calendar.current
        let days = cal.dateComponents(
            [.day],
            from: cal.startOfDay(for: now),
            to: cal.startOfDay(for: next)
        ).day ?? 0
        #expect(days == 90)
    }

    @Test func monthlyRuleAdvancesByOneMonth() {
        // 31-day month → 30-day month rolls over correctly. Calendar
        // clamps Jan 31 → Feb 28/29, matching iOS Calendar recurrence.
        let cal = Calendar.current
        let jan31 = cal.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 9, minute: 0))!
        let rule = RepeatRule(kind: .monthly)
        let next = rule.nextOccurrence(after: jan31)
        let comps = cal.dateComponents([.year, .month], from: next)
        #expect(comps.year == 2026)
        #expect(comps.month == 2)
    }

    // MARK: - MockNote.nextOccurrence

    @Test func nonRecurringNoteReturnsNil() {
        let note = reminder(rule: nil, occurredAt: now)
        #expect(note.nextOccurrence() == nil)
    }

    @Test func evergreenNoteReturnsNil() {
        // No occurredAt → no anchor for the rule to advance from.
        var note = reminder(rule: RepeatRule(kind: .yearly), occurredAt: now)
        // Synthesize an evergreen reminder via direct construction.
        note = MockNote(
            id: note.id,
            occurredAt: nil,
            type: note.type,
            content: note.content,
            notificationOffsets: note.notificationOffsets,
            repeatRule: note.repeatRule
        )
        #expect(note.nextOccurrence() == nil)
    }

    @Test func nextOccurrenceCopiesContentFields() {
        let original = reminder(rule: RepeatRule(kind: .yearly), occurredAt: now)
        let next = original.nextOccurrence()!
        #expect(next.type == original.type)
        #expect(next.content == original.content)
        #expect(next.notificationOffsets == original.notificationOffsets)
        #expect(next.repeatRule == original.repeatRule)
        #expect(next.tags == original.tags)
    }

    @Test func nextOccurrenceClearsResolutionFields() {
        // A completed recurring reminder spawning its next instance
        // must NOT carry the prior completion forward — the next
        // year's anniversary starts unresolved.
        let original = reminder(
            rule: RepeatRule(kind: .yearly),
            occurredAt: now,
            completed: now.addingTimeInterval(-3600)
        )
        let next = original.nextOccurrence()!
        #expect(next.completedAt == nil)
        #expect(next.cancelledAt == nil)
    }

    @Test func nextOccurrenceLinksBackViaRecurredFromId() {
        let original = reminder(rule: RepeatRule(kind: .yearly), occurredAt: now)
        let next = original.nextOccurrence()!
        #expect(next.recurredFromId == original.id)
    }

    @Test func nextOccurrenceGetsFreshId() {
        let original = reminder(rule: RepeatRule(kind: .yearly), occurredAt: now)
        let next = original.nextOccurrence()!
        #expect(next.id != original.id)
    }

    @Test func nextOccurrenceAdvancesOccurredAtPerRule() {
        let original = reminder(rule: RepeatRule(kind: .daily), occurredAt: now)
        let next = original.nextOccurrence(now: now)!
        let delta = next.occurredAt!.timeIntervalSince(now)
        #expect(delta == 86_400)
    }

    // MARK: - Late completion and month ends

    private let cal = Calendar.current
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 9))!
    }

    @Test func finishingLateSkipsToTheNextFutureDate() {
        // Due Monday, ticked off Thursday afternoon.
        let note = reminder(rule: RepeatRule(kind: .daily), occurredAt: date(2026, 3, 2))
        let next = note.nextOccurrence(now: date(2026, 3, 5).addingTimeInterval(6 * 3600))
        #expect(next?.occurredAt == date(2026, 3, 6), "Tuesday's would already be past, and never fire")
    }

    @Test func aLongForgottenDailyReminderCatchesUp() {
        let note = reminder(rule: RepeatRule(kind: .intervalDays, interval: 3), occurredAt: date(2020, 1, 1))
        let next = note.nextOccurrence(now: date(2026, 3, 5))!.occurredAt!
        #expect(next > date(2026, 3, 5) && next <= date(2026, 3, 8))
        let days = cal.dateComponents([.day], from: date(2020, 1, 1), to: next).day!
        #expect(days % 3 == 0, "Still on the original every-three-days rhythm")
    }

    @Test func monthEndRemindersReturnToTheThirtyFirst() {
        var note = reminder(rule: RepeatRule(kind: .monthly), occurredAt: date(2026, 1, 31))
        var days: [Int] = []
        for _ in 0..<4 {
            note = note.nextOccurrence(now: note.occurredAt!)!
            days.append(cal.component(.day, from: note.occurredAt!))
        }
        #expect(days == [28, 31, 30, 31])
    }

    @Test func leapDayRemindersReturnToTheTwentyNinth() {
        var note = reminder(rule: RepeatRule(kind: .yearly), occurredAt: date(2024, 2, 29))
        var days: [Int] = []
        for _ in 0..<4 {
            note = note.nextOccurrence(now: note.occurredAt!)!
            days.append(cal.component(.day, from: note.occurredAt!))
        }
        #expect(days == [28, 28, 28, 29])
    }

    @Test func movingAMonthEndReminderMovesTheSeries() {
        var feb = reminder(rule: RepeatRule(kind: .monthly), occurredAt: date(2026, 1, 31))
            .nextOccurrence(now: date(2026, 1, 31))!
        feb.occurredAt = date(2026, 2, 15)
        #expect(feb.nextOccurrence(now: date(2026, 2, 15))?.occurredAt == date(2026, 3, 15))
    }

    @Test func anchorDaySurvivesTheRoundTrip() throws {
        let rule = RepeatRule(kind: .monthly).carriedForward(from: date(2026, 1, 31))
        let json = try JSONEncoder().encode(rule)
        #expect(try JSONDecoder().decode(RepeatRule.self, from: json) == rule)
        #expect(rule.hasSameCadence(as: RepeatRule(kind: .monthly)))
        #expect(RepeatRule(kind: .monthly).carriedForward(from: date(2026, 1, 15)) == RepeatRule(kind: .monthly))
    }

    @Test func theNextOccurrenceAlwaysHasTheSameId() {
        let note = reminder(rule: RepeatRule(kind: .daily), occurredAt: now)
        #expect(note.nextOccurrence()?.id == note.nextOccurrence()?.id)
    }

    @Test func loggedSetsAreNotCopiedForward() {
        var note = reminder(rule: RepeatRule(kind: .weekly), occurredAt: now)
        note.workoutEntries = [WorkoutEntry(exerciseId: UUID(), name: "Squat", sets: [WorkoutSet(reps: 5, weightKg: 100)])]
        let next = note.nextOccurrence()!
        #expect(next.workoutEntries.map(\.name) == ["Squat"])
        #expect(next.workoutEntries[0].sets.isEmpty, "Planned, not performed")
    }
}
