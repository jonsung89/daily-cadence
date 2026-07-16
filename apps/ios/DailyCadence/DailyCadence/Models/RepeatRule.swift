import Foundation

/// Recurrence rule for a reminder. Mirrors the `notes.repeat_rule jsonb`
/// column added in the reminders migration. JSONB shape:
///
///     { "kind": "yearly|monthly|weekly|daily|interval_days",
///       "interval": 1,
///       "anchor": "due" }
///
/// Forward-compat: unknown `kind` values decode to `nil` so a future
/// addition (admin-panel introduces a new cadence) doesn't crash old
/// clients — they treat the note as non-repeating until they update.
///
/// **v1 supports** the four fixed-cadence kinds in the picker (`daily`,
/// `weekly`, `monthly`, `yearly`). `intervalDays` is reserved for a
/// future "Every N days" custom-interval UI; the model decodes it
/// already so a power user editing the row directly via SQL doesn't
/// break the round-trip.
///
/// **v1 anchor is always `due`.** v2 introduces `completion` so
/// "every 90 days from when I marked it done" works for car-maintenance
/// style cadences.
struct RepeatRule: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case daily, weekly, monthly, yearly
        case intervalDays = "interval_days"
    }

    enum Anchor: String, Codable, Hashable, Sendable {
        case due, completion
    }

    let kind: Kind
    let interval: Int
    let anchor: Anchor

    init(kind: Kind, interval: Int = 1, anchor: Anchor = .due) {
        self.kind = kind
        self.interval = interval
        self.anchor = anchor
    }

    // Tolerant decoder: unknown kind → throws DecodingError, caller
    // catches and treats as `nil` (no repeat). Same forward-compat
    // pattern as `BodyBlockDTO`'s default-to-paragraph in
    // `NotesRepository`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(Kind.self, forKey: .kind)
        self.interval = try c.decodeIfPresent(Int.self, forKey: .interval) ?? 1
        self.anchor = try c.decodeIfPresent(Anchor.self, forKey: .anchor) ?? .due
    }

    private enum CodingKeys: String, CodingKey {
        case kind, interval, anchor
    }

    /// User-facing label for the picker / chip. Sentence case per the
    /// design system voice rules.
    var displayLabel: String {
        switch kind {
        case .daily:        return interval == 1 ? "Daily" : "Every \(interval) days"
        case .weekly:       return interval == 1 ? "Weekly" : "Every \(interval) weeks"
        case .monthly:      return interval == 1 ? "Monthly" : "Every \(interval) months"
        case .yearly:       return interval == 1 ? "Yearly" : "Every \(interval) years"
        case .intervalDays: return "Every \(interval) days"
        }
    }

    /// The four cadences shown as picker rows in `RepeatPickerSheet`.
    /// `intervalDays` is reserved for a future custom-interval UI and
    /// not in this list (v1 picker scope).
    static let pickerCadences: [RepeatRule] = [
        RepeatRule(kind: .daily),
        RepeatRule(kind: .weekly),
        RepeatRule(kind: .monthly),
        RepeatRule(kind: .yearly),
    ]

    /// Advances a base date by one cadence interval. Calendar-aware so
    /// DST shifts and month-length variation don't drift the time of
    /// day or land on impossible dates (Feb 30 etc — Calendar handles
    /// the rollover by clamping to the last valid day of the target
    /// month, matching iOS Calendar's recurrence behavior).
    ///
    /// Used by `TimelineStore.spawnNextOccurrence(from:)` when the
    /// user marks a recurring reminder done — the spawned next-row's
    /// `occurredAt` = `nextOccurrence(after: parent.occurredAt)`.
    func nextOccurrence(after date: Date, calendar: Calendar = .current) -> Date {
        let component: Calendar.Component
        switch kind {
        case .daily, .intervalDays: component = .day
        case .weekly:               component = .weekOfYear
        case .monthly:              component = .month
        case .yearly:               component = .year
        }
        return calendar.date(byAdding: component, value: interval, to: date) ?? date
    }
}
