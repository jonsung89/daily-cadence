import SwiftUI

/// A row on the daily timeline: right-aligned time column, a vertical rail
/// with a colored dot, and a generic trailing slot (typically a `NoteCard`).
///
/// Matches the geometry in `mobile.css`:
/// - Time column ~40pt wide, mono 10pt, `fg-2`, top-aligned ~18pt from top
/// - Rail: 1pt `border-1` vertical line running the full row height
/// - Dot: 12pt circle in the type's pigment, positioned ~20pt from the top,
///   with a 4pt `bg-1` ring that visually "breaks" the line at the dot
///
/// Stack multiple `TimelineItem`s in a `VStack(spacing: 0)` and the rails
/// connect into a single continuous vertical line. Use `lineStyle` to hide
/// the line above the first item or below the last item — the timeline
/// should appear to start at the first dot and end at the last.

/// How much of the vertical rail to draw on a `TimelineItem`.
///
/// Defined at the top level (rather than nested inside `TimelineItem`) so
/// callers can reference it without having to restate the generic type
/// parameter — e.g., `TimelineLineStyle.belowDotOnly` reads cleanly vs.
/// `TimelineItem<NoteCard>.LineStyle.belowDotOnly`.
enum TimelineLineStyle {
    /// Line runs full height (use for middle items).
    case full
    /// Line only below the dot (use for the first item in a timeline).
    case belowDotOnly
    /// Line only above the dot (use for the last item).
    case aboveDotOnly
    /// No rail line, just the dot (use for a single-item timeline).
    case dotOnly
}

struct TimelineItem<Trailing: View>: View {
    /// Source date for the timestamp column. The view formats this
    /// into a stacked two-line display (digits over AM/PM) so the
    /// column can be ~36pt wide instead of the prior 56pt single-line.
    /// Locale-aware — 24-hour locales render only the digits line.
    /// Pass `nil` for evergreen notes (the column shows a `—` placeholder).
    let occurredAt: Date?
    let type: NoteType
    let lineStyle: TimelineLineStyle
    /// Reminders v1 — when non-nil, the rail's pigment dot is replaced
    /// with a bell glyph whose color reflects the reminder's state
    /// (type pigment for scheduled, alert red for overdue, warm gray
    /// for resolved). `nil` for non-reminder rows — the regular
    /// pigment dot still renders.
    let reminderState: ReminderState?
    /// Hour-grouped timestamps (Jon, 2026-07-22): the first note of an
    /// hour shows the full stack (hour / minute / AM); later notes in
    /// the same hour show only ":mm" — the repeated big hour read as
    /// noise on busy hours. Agenda-view convention (Apple Health,
    /// Google Calendar).
    let showsHour: Bool
    @ViewBuilder let trailing: () -> Trailing

    init(
        occurredAt: Date?,
        type: NoteType,
        lineStyle: TimelineLineStyle = .full,
        reminderState: ReminderState? = nil,
        showsHour: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.occurredAt = occurredAt
        self.type = type
        self.lineStyle = lineStyle
        self.reminderState = reminderState
        self.showsHour = showsHour
        self.trailing = trailing
    }

    /// Three-line stack: hour (semibold) over minute (regular) over
    /// period (smaller, dimmer, hidden in 24-hour locales). Hour and
    /// minute share size so they line up as a typographic block;
    /// weight carries the hour-emphasis instead of size. `monospacedDigit`
    /// keeps "08" and "39" exactly the same width.
    @ViewBuilder
    private var timeColumn: some View {
        VStack(alignment: .center, spacing: 0) {
            if let occurredAt {
                let parts = Self.formatTime(occurredAt)
                if showsHour {
                    Text(parts.hour)
                        .font(.system(size: 16, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(Color.DS.ink)
                    Text(parts.minute)
                        .font(.system(size: 16, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(Color.DS.ink)
                    if let period = parts.period {
                        Text(period)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color.DS.ink.opacity(0.6))
                            .padding(.top, 1)
                    }
                } else {
                    // Same hour as the note above: minutes only.
                    Text(":" + parts.minute)
                        .font(.system(size: 16, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(Color.DS.ink.opacity(0.65))
                }
            } else {
                Text("\u{2014}")  // em-dash placeholder
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.6))
            }
        }
        .lineLimit(1)
    }

    /// Splits a date into the three parts the stacked column renders.
    /// Always two-digit hour and minute so every line in the stack
    /// occupies an identical pixel width — the column reads as a
    /// digital-clock block rather than a ragged left edge between
    /// single-digit and double-digit hours.
    ///
    /// Locale-aware:
    ///   - 12-hour locales (en_US, etc.): "06" / "45" / "PM"
    ///   - 24-hour locales (de_DE, etc.): "18" / "45" + nil period
    ///
    /// Static + pure so callers can verify formatting via
    /// `TimelineItemTests` without instantiating the view.
    static func formatTime(_ date: Date) -> (hour: String, minute: String, period: String?) {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let hour24 = comps.hour ?? 0
        let minute = comps.minute ?? 0

        // `j` template skeleton — Apple's recommended way to ask
        // "what's the locale's preferred hour format?" Returns "h" /
        // "ha" for 12-hour, "H" / "HH" for 24-hour.
        let template = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h"
        let is12Hour = template.contains("h")

        if is12Hour {
            let hour12 = (hour24 == 0) ? 12 : (hour24 > 12 ? hour24 - 12 : hour24)
            let period = hour24 < 12 ? "AM" : "PM"
            return (
                String(format: "%02d", hour12),
                String(format: "%02d", minute),
                period
            )
        } else {
            return (
                String(format: "%02d", hour24),
                String(format: "%02d", minute),
                nil
            )
        }
    }

    /// Color for the rail's bell glyph (when in reminder mode), keyed
    /// off lifecycle state. Matches the leading-bar color the card's
    /// `barColor(for:)` produces so the rail + card read as unified.
    private func railMarkerColor(for state: ReminderState) -> Color {
        switch state {
        case .scheduled: return type.color
        case .completed, .cancelled: return Color.DS.warmGray
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Three-line stacked time column. Each line is at most 2
            // characters wide ("12" / "59" / "PM"). Hour + minute
            // share font size + monospaced digits so the two lines
            // are exactly the same pixel width and stack as a clean
            // typographic block; weight does the emphasis work
            // (semibold hour, regular minute). Centered so the digits
            // align on a shared vertical axis even when the AM/PM
            // glyph below is a slightly different rendered width.
            timeColumn
                // `.trailing` so the digits hug the rail side of the
                // column instead of floating in the middle — visually
                // tightens the time → rail relationship and balances
                // the whitespace on either side of the time block
                // against the screen edge. The VStack's own
                // `.center` alignment is what keeps hour / minute /
                // period stacked on a shared axis.
                .frame(width: 32, alignment: .trailing)
                .padding(.top, 13)

            // Rail column — line + dot/bell centered in a 20pt-wide lane
            ZStack(alignment: .top) {
                // Vertical rail line — drawn first so the marker covers it
                railLine
                // Marker with cream ring so the line appears "broken" at it.
                // Reminder rows swap the inner pigment circle for a bell
                // glyph in the same pigment color — same visual footprint,
                // different shape.
                ZStack {
                    Circle()
                        .fill(Color.DS.bg1)
                        .frame(width: 20, height: 20)
                    if let state = reminderState {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(railMarkerColor(for: state))
                            .accessibilityLabel("Reminder")
                    } else {
                        Circle()
                            .fill(type.color)
                            .frame(width: 12, height: 12)
                    }
                }
                .padding(.top, 14)
            }
            .frame(width: 20)

            // Trailing slot — typically a NoteCard
            trailing()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var railLine: some View {
        switch lineStyle {
        case .full:
            Rectangle()
                .fill(Color.DS.border1)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
        case .belowDotOnly:
            VStack(spacing: 0) {
                Spacer().frame(height: 24)  // 14pt top padding + 10pt half-dot
                Rectangle()
                    .fill(Color.DS.border1)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
            }
        case .aboveDotOnly:
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.DS.border1)
                    .frame(width: 1, height: 24)
                Spacer()
            }
        case .dotOnly:
            EmptyView()
        }
    }
}

#Preview("Three items, light") {
    VStack(spacing: 0) {
        TimelineItem(occurredAt: MockNotes.todayAt(7, 32), type: .workout, lineStyle: .belowDotOnly) {
            NoteCard(
                type: .workout,
                title: "Leg day — felt strong",
                message: "PR attempt on squats today. 225 × 6."
            )
        }
        TimelineItem(occurredAt: MockNotes.todayAt(12, 15), type: .meal, lineStyle: .full) {
            NoteCard(
                type: .meal,
                title: "Sushi bowl with coworkers"
            )
        }
        TimelineItem(occurredAt: MockNotes.todayAt(18, 20), type: .activity, lineStyle: .full) {
            NoteCard(
                type: .activity,
                title: "4.2 mile walk",
                message: "Looped around the neighborhood at dusk."
            )
        }
        TimelineItem(occurredAt: MockNotes.todayAt(23, 2), type: .sleep, lineStyle: .aboveDotOnly) {
            NoteCard(
                type: .sleep,
                title: "Lights out",
                message: "Planning 7h."
            )
        }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 20)
    .background(Color.DS.bg1)
}

#Preview("Three items, dark") {
    VStack(spacing: 0) {
        TimelineItem(occurredAt: MockNotes.todayAt(7, 32), type: .workout, lineStyle: .belowDotOnly) {
            NoteCard(
                type: .workout,
                title: "Leg day — felt strong",
                message: "PR attempt on squats today. 225 × 6."
            )
        }
        TimelineItem(occurredAt: MockNotes.todayAt(12, 15), type: .meal, lineStyle: .full) {
            NoteCard(
                type: .meal,
                title: "Sushi bowl with coworkers"
            )
        }
        TimelineItem(occurredAt: MockNotes.todayAt(23, 2), type: .sleep, lineStyle: .aboveDotOnly) {
            NoteCard(
                type: .sleep,
                title: "Lights out",
                message: "Planning 7h."
            )
        }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 20)
    .background(Color.DS.bg1)
    .preferredColorScheme(.dark)
}
