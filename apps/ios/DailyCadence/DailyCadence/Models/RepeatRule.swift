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
    /// Day of month a monthly/yearly reminder really belongs on, kept when a
    /// shorter month pulled it back (the 31st, currently showing Feb 28).
    /// `nil` for everything else. Optional key in `repeat_rule`.
    var anchorDay: Int? = nil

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
        self.anchorDay = try c.decodeIfPresent(Int.self, forKey: .anchorDay)
    }

    private enum CodingKeys: String, CodingKey {
        case kind, interval, anchor
        case anchorDay = "anchor_day"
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

    /// The next date in this cadence after `date`, skipping ahead until it's
    /// later than `notBefore`. Calendar-aware, so DST shifts don't move the
    /// time of day and impossible dates clamp to the last day of the month
    /// (Jan 31 → Feb 28).
    ///
    /// Steps are always counted from `date` itself rather than from the
    /// previous result, and `anchorDay` remembers a clamped day, so a
    /// month-end reminder returns to the 31st instead of staying on the 28th.
    func nextOccurrence(
        after date: Date,
        notBefore: Date = .distantPast,
        calendar: Calendar = .current
    ) -> Date {
        let component: Calendar.Component
        switch kind {
        case .daily, .intervalDays: component = .day
        case .weekly:               component = .weekOfYear
        case .monthly:              component = .month
        case .yearly:               component = .year
        }
        let step = max(interval, 1)
        let anchor = effectiveAnchorDay(for: date, calendar: calendar)

        // Start near `notBefore` so a long-forgotten daily reminder doesn't
        // walk every day since. One step back covers clamping.
        let elapsed = notBefore > date
            ? calendar.dateComponents([component], from: date, to: notBefore).value(for: component) ?? 0
            : 0
        var multiple = max(1, elapsed / step)
        while true {
            guard let stepped = calendar.date(byAdding: component, value: step * multiple, to: date) else {
                return date
            }
            let next = restore(anchorDay: anchor, in: stepped, calendar: calendar)
            if next > notBefore { return next }
            multiple += 1
        }
    }

    /// The rule to store on the occurrence after `date`: the same cadence,
    /// remembering a day of month that shorter months can't hold.
    func carriedForward(from date: Date, calendar: Calendar = .current) -> RepeatRule {
        var rule = self
        rule.anchorDay = effectiveAnchorDay(for: date, calendar: calendar)
        return rule
    }

    /// Same cadence, ignoring the remembered month-end day. Used by pickers
    /// to decide which row is selected.
    func hasSameCadence(as other: RepeatRule) -> Bool {
        kind == other.kind && interval == other.interval
    }

    /// `anchorDay` if `date` is still sitting on its clamped position,
    /// otherwise the date's own day when a shorter month could clamp it.
    /// A user who moved the reminder to the 15th gets the 15th from then on.
    private func effectiveAnchorDay(for date: Date, calendar: Calendar) -> Int? {
        guard kind == .monthly || kind == .yearly else { return nil }
        let day = calendar.component(.day, from: date)
        if let anchorDay, anchorDay > day,
           let days = calendar.range(of: .day, in: .month, for: date), day == days.count {
            return anchorDay
        }
        return day > 28 ? day : nil
    }

    private func restore(anchorDay: Int?, in date: Date, calendar: Calendar) -> Date {
        guard let anchorDay,
              let days = calendar.range(of: .day, in: .month, for: date) else { return date }
        let shift = min(anchorDay, days.count) - calendar.component(.day, from: date)
        guard shift != 0 else { return date }
        return calendar.date(byAdding: .day, value: shift, to: date) ?? date
    }
}
