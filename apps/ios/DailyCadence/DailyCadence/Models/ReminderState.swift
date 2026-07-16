import Foundation

/// Computed lifecycle state of a reminder note. Derived from the note's
/// shape (`occurredAt`, `notificationOffsets`, `completedAt`,
/// `cancelledAt`).
///
/// `resolve(_:now:)` returns `nil` for non-reminder notes — pure
/// journal entries (no `occurredAt` or no `notificationOffsets`)
/// don't have a reminder lifecycle to be in.
///
/// **No `.overdue` state.** A past unresolved reminder is just
/// `.scheduled(occurredAt: <past date>)` — the schedule text adapts
/// to "Yesterday, 9:00 AM" / "May 12, 9:00 AM" automatically. We
/// don't paint past reminders red or label them "Overdue" because
/// DailyCadence is journal-first: most reminders are *events* the
/// user remembered (doctor's appointment, anniversary) rather than
/// *todos* that need action. Apple Reminders' red-date pattern
/// applies to a TODO model that doesn't fit ours; loud alarms on
/// past anniversaries / appointments would be wrong. If a user
/// genuinely wants to track resolution, the long-press → Mark done
/// affordance is still available.
///
/// **State priority** (highest first): completed → cancelled →
/// scheduled. Both `completedAt` and `cancelledAt` shouldn't coexist
/// on the same note (the long-press menu surfaces them as mutually
/// exclusive actions), but if they did, completed wins because it's
/// the more affirmative outcome.
enum ReminderState: Hashable, Sendable {
    case scheduled(occurredAt: Date)
    case completed(occurredAt: Date, completedAt: Date)
    case cancelled(occurredAt: Date, cancelledAt: Date)

    /// Resolves the lifecycle state for `note` at the given moment.
    /// Convenience wrapper for callers that hold a full `MockNote`.
    static func resolve(_ note: MockNote, now: Date = .now) -> ReminderState? {
        resolve(
            occurredAt: note.occurredAt,
            notificationOffsets: note.notificationOffsets,
            completedAt: note.completedAt,
            cancelledAt: note.cancelledAt,
            now: now
        )
    }

    /// Primitives version — used by `NoteCard`, which takes individual
    /// fields (not a `MockNote`) to keep its init backwards-compatible
    /// across preview / non-Timeline call sites that pre-date
    /// reminders.
    ///
    /// `now` is currently unused (we no longer split past vs. future
    /// into a separate state) but stays in the signature so callers
    /// don't have to be updated and tests can keep pinning a clock
    /// for future state-rules that may need it.
    static func resolve(
        occurredAt: Date?,
        notificationOffsets: [Int],
        completedAt: Date? = nil,
        cancelledAt: Date? = nil,
        now: Date = .now
    ) -> ReminderState? {
        _ = now
        guard let occurredAt, !notificationOffsets.isEmpty else { return nil }
        if let completed = completedAt {
            return .completed(occurredAt: occurredAt, completedAt: completed)
        }
        if let cancelled = cancelledAt {
            return .cancelled(occurredAt: occurredAt, cancelledAt: cancelled)
        }
        return .scheduled(occurredAt: occurredAt)
    }

    /// `true` for `.completed` and `.cancelled` — states where the
    /// reminder is no longer active. UI uses this to decide whether to
    /// hide the bell icon in the rail / row, dim the card, etc.
    var isResolved: Bool {
        switch self {
        case .completed, .cancelled: return true
        case .scheduled:             return false
        }
    }

    /// Long-press menu label for "undo this resolution," shown only
    /// when the state is already resolved. Wording mirrors what the
    /// user just did (Restore for cancelled; "Mark as not done" for
    /// completed) so the action reads as a clean undo, not a confusing
    /// generic.
    var restoreLabel: String {
        switch self {
        case .completed: return "Mark as not done"
        case .cancelled: return "Restore"
        case .scheduled: return "Restore"  // unreachable in UI
        }
    }
}
