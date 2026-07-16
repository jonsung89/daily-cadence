import Foundation
import Testing
@testable import DailyCadence

/// Coverage for `ReminderState.resolve`. The state enum drives the
/// card's leading-bar color, the row label / foreground color, and
/// the rail bell color — it's the single source of truth for "what
/// state is this reminder in," so the resolution rules need to be
/// pinned.
struct ReminderStateTests {

    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    @Test func nonReminderNotesResolveToNil() {
        // Pure journal entry — no offsets even though there's an
        // occurredAt. Should not be a reminder.
        let result = ReminderState.resolve(
            occurredAt: now.addingTimeInterval(86_400),
            notificationOffsets: [],
            now: now
        )
        #expect(result == nil)
    }

    @Test func evergreenNotesResolveToNil() {
        // No occurredAt at all — a "running list" / no-time note.
        let result = ReminderState.resolve(
            occurredAt: nil,
            notificationOffsets: [60],
            now: now
        )
        #expect(result == nil)
    }

    @Test func futureNoteWithOffsetsIsScheduled() {
        let occurredAt = now.addingTimeInterval(86_400)  // 1 day from now
        let result = ReminderState.resolve(
            occurredAt: occurredAt,
            notificationOffsets: [60],
            now: now
        )
        #expect(result == .scheduled(occurredAt: occurredAt))
    }

    @Test func pastUnresolvedReminderStaysScheduled() {
        // DailyCadence is journal-first — past reminders that weren't
        // marked done don't get an alarm-y "Overdue" state. They're
        // treated as scheduled-with-past-date so the row renders as
        // a journal entry ("Yesterday, 9:00 AM" in regular ink).
        let occurredAt = now.addingTimeInterval(-3600)  // 1 hour ago
        let result = ReminderState.resolve(
            occurredAt: occurredAt,
            notificationOffsets: [60],
            now: now
        )
        #expect(result == .scheduled(occurredAt: occurredAt))
    }

    @Test func completedAtPromotesToCompleted() {
        // Completed wins regardless of whether the original time is
        // past or future (rare to mark something "done" before its
        // schedule, but the data shape allows it).
        let occurredAt = now.addingTimeInterval(-3600)
        let completedAt = now.addingTimeInterval(-1800)
        let result = ReminderState.resolve(
            occurredAt: occurredAt,
            notificationOffsets: [60],
            completedAt: completedAt,
            now: now
        )
        #expect(result == .completed(occurredAt: occurredAt, completedAt: completedAt))
    }

    @Test func cancelledAtPromotesToCancelled() {
        let occurredAt = now.addingTimeInterval(86_400)
        let cancelledAt = now.addingTimeInterval(-300)
        let result = ReminderState.resolve(
            occurredAt: occurredAt,
            notificationOffsets: [60],
            cancelledAt: cancelledAt,
            now: now
        )
        #expect(result == .cancelled(occurredAt: occurredAt, cancelledAt: cancelledAt))
    }

    @Test func bothCompletedAndCancelledFavorsCompleted() {
        // Edge case — shouldn't happen in practice (the long-press
        // menu treats them as mutually exclusive) but if both are
        // somehow set, completed wins because it's the more
        // affirmative outcome. Documented in the resolve doc-comment.
        let occurredAt = now.addingTimeInterval(-3600)
        let completedAt = now.addingTimeInterval(-1800)
        let cancelledAt = now.addingTimeInterval(-1700)
        let result = ReminderState.resolve(
            occurredAt: occurredAt,
            notificationOffsets: [60],
            completedAt: completedAt,
            cancelledAt: cancelledAt,
            now: now
        )
        if case .completed = result {} else {
            Issue.record("Expected .completed when both completedAt and cancelledAt are set, got \(String(describing: result))")
        }
    }

    @Test func isResolvedFlagsResolvedStates() {
        let occurredAt = now
        #expect(ReminderState.scheduled(occurredAt: occurredAt).isResolved == false)
        #expect(ReminderState.completed(occurredAt: occurredAt, completedAt: now).isResolved == true)
        #expect(ReminderState.cancelled(occurredAt: occurredAt, cancelledAt: now).isResolved == true)
    }
}
