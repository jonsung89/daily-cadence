import SwiftUI

/// Header row for notes that are scheduled reminders (non-empty
/// `notification_offsets` + a non-nil `occurred_at`). Rendered in
/// place of the regular `TypeBadge` head on those cards.
///
/// Communicates at a glance, in priority order:
///   1. **Bell glyph** — "this is a reminder, it will fire"
///   2. **Schedule pill** — "Tomorrow, 9:00 AM" / "Wed, 9:00 AM" /
///      "May 15, 9:00 AM" depending on time horizon
///   3. **Repeat arrow** — only when `repeatRule` is non-nil
///
/// Lead-time count (how many offsets will fire) is intentionally
/// not surfaced here — was tried as small pigment dots, blended into
/// KeepCard's type-tinted background. The information is one tap
/// away in the editor; the card stays uncluttered.
///
/// Together with the leading 3pt pigment bar drawn by the parent
/// card, this matches the "scheduled event" affordance pattern
/// across iOS Reminders, Apple Calendar, Things 3, and Microsoft
/// To Do — without breaking the journal-card aesthetic that the
/// rest of the app shares.
///
/// State styling (overdue / completed / cancelled) layers on top in
/// Chunk 6 — the bar's color and the row's foreground colors swap
/// per state, the layout stays the same.
struct ReminderHeaderRow: View {
    /// Computed lifecycle state of the underlying note. Drives both
    /// the row's text label and its foreground color in one signal.
    let state: ReminderState

    /// Recurrence rule. Repeat icon only renders on unresolved states
    /// (scheduled / overdue) — a completed or cancelled occurrence
    /// has nothing left to repeat from this row; if the note recurs,
    /// the next instance shows up as its own card.
    let repeatRule: RepeatRule?

    /// Two contexts:
    ///
    /// - `.compact` — used by `NoteCard` (Timeline rail). The rail
    ///   already shows the time in its left column AND a bell glyph
    ///   in place of the type dot, so the row drops both: bell hidden,
    ///   schedule pill shows only the relative-day word ("Tomorrow"
    ///   / "Wed" / "May 15"). Pairs naturally with the rail's
    ///   "9:00 AM" — full info, no duplicates on the same line.
    ///
    /// - `.condensed` — used by `KeepCard` (Board grid). No rail, so
    ///   the row renders the full schedule pill: bell + "Tomorrow,
    ///   9:00 AM" + repeat icon. This is the canonical reminder pill
    ///   most apps surface.
    let size: Size

    enum Size {
        case compact
        case condensed
    }

    var body: some View {
        HStack(spacing: 6) {
            // Bell only on `.condensed` (Board, no rail) AND only for
            // unresolved states. A completed or cancelled card on Board
            // gets a "Completed Tue" / "Cancelled" label sans bell —
            // matches the iOS Reminders pattern where checked-off
            // items shed their bell.
            if size == .condensed, !state.isResolved {
                Image(systemName: "bell.fill")
                    .font(.system(size: bellSize, weight: .regular))
                    .foregroundStyle(Color.DS.ink)
            }
            Text(label)
                .font(.DS.sans(size: textSize, weight: .semibold))
                .foregroundStyle(textColor)
                .lineLimit(1)
            if !state.isResolved, repeatRule != nil {
                Image(systemName: "repeat")
                    .font(.system(size: bellSize - 1, weight: .regular))
                    .foregroundStyle(textColor.opacity(0.7))
                    .accessibilityLabel("Repeats")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Display text for the row's pill, derived from state.
    private var label: String {
        switch state {
        case .scheduled(let occurredAt):
            return Self.scheduleText(for: occurredAt, includeTime: size == .condensed)
        case .completed(_, let completedAt):
            return "Completed " + Self.relativeBrief(for: completedAt)
        case .cancelled:
            return "Cancelled"
        }
    }

    /// Foreground color for the label (and the repeat icon, dimmed).
    /// Past unresolved reminders stay in regular ink — DailyCadence
    /// treats past reminders as journal entries by default, so no
    /// loud red-overdue treatment.
    private var textColor: Color {
        switch state {
        case .scheduled: return Color.DS.ink
        case .completed, .cancelled: return Color.DS.fg2
        }
    }

    private var bellSize: CGFloat {
        switch size {
        case .compact:   return 12
        case .condensed: return 10
        }
    }

    private var textSize: CGFloat {
        switch size {
        case .compact:   return 13
        case .condensed: return 11
        }
    }

    /// Compact relative descriptor for "Completed {brief}" labels.
    /// Today → "3:42 PM"; yesterday → "yesterday"; within a week →
    /// "Tue"; older → "May 15". Mirrors how iOS Reminders / Things
    /// timestamp completed items.
    static func relativeBrief(for date: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) {
            return date.formatted(.dateTime.hour().minute())
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
           cal.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        let daysAgo = cal.dateComponents(
            [.day],
            from: cal.startOfDay(for: date),
            to: cal.startOfDay(for: now)
        ).day ?? 0
        if daysAgo >= 0, daysAgo < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Localized "when will this fire" pill text. Formats the date
    /// relative to `now` so reminders close in time read as "Today" /
    /// "Tomorrow" / "Wed" rather than always showing a full date.
    ///
    /// `includeTime` controls whether the time-of-day suffix
    /// ("…, 9:00 AM") is appended. Set true on `.condensed` (Board)
    /// because the row is the only place the time appears on that
    /// card. Set false on `.compact` (Timeline) because the rail's
    /// time column already shows the time — duplicating it inside
    /// the card prints "9:00 AM" twice on the same row.
    ///
    /// Pure / static so `ReminderHeaderRowTests` can pin `now` and
    /// verify each branch without instantiating a SwiftUI view or
    /// waiting on the wall clock.
    static func scheduleText(for date: Date, now: Date = .now, includeTime: Bool = true) -> String {
        let cal = Calendar.current
        let timeSuffix = includeTime ? ", \(date.formatted(.dateTime.hour().minute()))" : ""

        // `Calendar.isDateInToday/Tomorrow/Yesterday` compare against the
        // wall clock and would ignore the injected `now` — same-day checks
        // against offsets of `now` keep this function actually pure.
        if cal.isDate(date, inSameDayAs: now) { return "Today\(timeSuffix)" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           cal.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow\(timeSuffix)" }

        // Past
        if date < now {
            if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
               cal.isDate(date, inSameDayAs: yesterday) { return "Yesterday\(timeSuffix)" }
            return date.formatted(.dateTime.month(.abbreviated).day()) + timeSuffix
        }

        // Future — show weekday name when within the next week, full
        // date otherwise. The cutoff is 7 days inclusive.
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
        if days < 7 {
            let dayStr = date.formatted(.dateTime.weekday(.abbreviated))
            return "\(dayStr)\(timeSuffix)"
        }
        return date.formatted(.dateTime.month(.abbreviated).day()) + timeSuffix
    }
}
