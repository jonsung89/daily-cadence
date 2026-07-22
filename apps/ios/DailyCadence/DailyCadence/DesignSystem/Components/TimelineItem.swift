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
    /// Hour-grouped timestamps, round 2 (Jon, 2026-07-22): the hour
    /// lives in a `TimelineHourHeader` above each group, and every card
    /// shows a compact single-line "9:07" — small, light, unambiguous
    /// (the ":13"-only variant read like seconds). Agenda-view
    /// convention (Apple Health, Google Calendar).
    let compactTime: Bool
    @ViewBuilder let trailing: () -> Trailing

    init(
        occurredAt: Date?,
        type: NoteType,
        lineStyle: TimelineLineStyle = .full,
        reminderState: ReminderState? = nil,
        compactTime: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.occurredAt = occurredAt
        self.type = type
        self.lineStyle = lineStyle
        self.reminderState = reminderState
        self.compactTime = compactTime
        self.trailing = trailing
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
        // 2026-07-22 layout: the old 32pt stacked time column is gone —
        // the rail lane hugs the screen edge and the (compact) time
        // sits at the card's top-left instead, buying the card ~44pt
        // of width. The rail line breaks per hour group (the caller
        // computes group-scoped `lineStyle`s), so each hour reads as
        // its own segment under its header.
        HStack(alignment: .top, spacing: 12) {
            // Slim rail lane — line + dot/bell.
            ZStack(alignment: .top) {
                railLine
                // Marker with cream ring so the line appears "broken"
                // at it. Reminder rows swap the pigment circle for a
                // bell glyph in the same color.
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
            }
            .frame(width: 20)

            VStack(alignment: .leading, spacing: 5) {
                // Compact clock time at the card's top-left ("9:07";
                // the hour header above the group carries AM/PM).
                Text(occurredAt.map(Self.compactTime) ?? "\u{2014}")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
                trailing()
            }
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

extension TimelineItem {
    /// "9:07" (12-hour locales, no period — the header carries AM/PM)
    /// or "18:45" (24-hour). Hour drops its leading zero so the line
    /// reads as a clock time at a glance.
    static func compactTime(_ date: Date) -> String {
        let parts = formatTime(date)
        let hour = String(Int(parts.hour) ?? 0)
        return "\(hour):\(parts.minute)"
    }
}

/// Section header for an hour group on the timeline: "9 AM" as a
/// substantial group label (2026-07-22 — the first pass was 11pt
/// warm-gray and read as an afterthought). Aligned with the cards'
/// leading edge; the rail deliberately BREAKS at headers so each hour
/// group reads as its own segment.
struct TimelineHourHeader: View {
    let date: Date

    var body: some View {
        Text(Self.label(for: date))
            .font(.DS.sans(size: 15, weight: .bold))
            .tracking(0.6)
            .textCase(.uppercase)
            .foregroundStyle(Color.DS.ink.opacity(0.85))
            .padding(.leading, 32)   // rail lane (20) + row spacing (12)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "9 AM" / "12 PM" (12-hour locales) or "18" style per locale.
    static func label(for date: Date) -> String {
        date.formatted(.dateTime.hour())
    }
}
