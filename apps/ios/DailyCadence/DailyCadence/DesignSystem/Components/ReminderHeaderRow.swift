import SwiftUI

/// Schedule, recurrence, and resolution for a reminder card.
struct ReminderHeaderRow: View {
    /// Computed lifecycle state of the underlying note. Drives both
    /// the row's text label and its foreground color in one signal.
    let state: ReminderState

    /// Recurrence rule. Repeat icon only renders on unresolved states
    /// (scheduled / overdue) — a completed or cancelled occurrence
    /// has nothing left to repeat from this row; if the note recurs,
    /// the next instance shows up as its own card.
    let repeatRule: RepeatRule?

    let size: Size
    var foreground: CardForeground = .standard

    enum Size {
        case compact
        case condensed
    }

    var body: some View {
        HStack(spacing: 6) {
            if !state.isResolved {
                Image(systemName: "bell.fill")
                    .font(.system(size: bellSize, weight: .regular))
                    .foregroundStyle(foreground.primary)
            }
            Text(label)
                .contentTransition(.opacity)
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
        case .scheduled: return foreground.primary
        case .completed, .cancelled: return foreground.secondary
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
    /// card. Set false on `.compact` (Timeline) because the timeline card header
    /// already shows the time — duplicating it inside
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
