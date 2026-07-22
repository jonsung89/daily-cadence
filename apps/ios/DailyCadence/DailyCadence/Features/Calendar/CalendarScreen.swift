import SwiftUI

/// Monthly overview of logged activity (wireframe Screen 6).
///
/// - Month grid with per-day pigment dots (one per note type present,
///   capped at 4), day-mark emojis in the cell corner, and a sage ring
///   on today — same visual language as the Today week strip.
/// - Tap a day → jump to the Today tab at that date (works for empty
///   days too: the timeline's empty state + FAB is the "create here"
///   affordance).
/// - Long-press a day → the shared day-mark emoji picker.
/// - Chevrons / horizontal swipe page months; tapping the title opens
///   the jump-to-date sheet; a "Today" pill appears when displaying
///   any month other than the current one.
///
/// Data: `MonthSummaryStore` (stale-while-revalidate per month + ±1
/// month prefetch) — one narrow query per month, nothing heavier.
struct CalendarScreen: View {
    /// Host-provided navigation: land the user on the Today tab at
    /// this date. Mirrors `TimelineScreen.onOpenSettings`.
    var onOpenDay: (Date) -> Void = { _ in }

    @State private var displayedMonth = MonthGridModel.monthStart(containing: .now, calendar: .current)
    /// +1 when navigating forward (next month slides in from trailing),
    /// -1 backward. Drives the asymmetric slide transition.
    @State private var slideDirection: Int = 1
    /// Day whose emoji picker is up (long-press).
    @State private var markPickerDay: Date? = nil
    @State private var isJumpPickerPresented = false
    /// Day cell currently held down (scale feedback, mirrors week strip).
    @State private var pressingDay: Date? = nil

    private let cal = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                weekdayRow
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                monthGrid
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                legend
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
            }
            .padding(.bottom, 24)
        }
        .background(Color.DS.bg1)
        .task(id: MonthLoadKey(
            userId: AuthStore.shared.currentUserId,
            month: displayedMonth
        )) {
            guard let userId = AuthStore.shared.currentUserId else { return }
            await MonthSummaryStore.shared.load(userId: userId, month: displayedMonth)
            // Warm the neighbors so swipes render instantly.
            await MonthSummaryStore.shared.prefetch(
                userId: userId,
                month: MonthGridModel.addMonths(-1, to: displayedMonth, calendar: cal)
            )
            await MonthSummaryStore.shared.prefetch(
                userId: userId,
                month: MonthGridModel.addMonths(1, to: displayedMonth, calendar: cal)
            )
        }
        .sheet(isPresented: $isJumpPickerPresented) {
            DatePickerSheet(
                selection: displayedMonth,
                onSelect: { picked in
                    navigate(to: MonthGridModel.monthStart(containing: picked, calendar: cal))
                    isJumpPickerPresented = false
                },
                onDismiss: { isJumpPickerPresented = false }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $markPickerDay) { day in
            EmojiPickerSheet(
                subtitle: "Mark this day",
                title: day.formatted(.dateTime.weekday(.wide).month().day()),
                commonlyUsed: DayMarkPickerConfig.commonlyUsed,
                recentStorageKey: DayMarkPickerConfig.recentStorageKey,
                currentSelection: DayMarkStore.shared.emoji(for: day),
                onSelect: { emoji in
                    DayMarkStore.shared.set(day: day, emoji: emoji)
                    markPickerDay = nil
                },
                onRemove: DayMarkStore.shared.emoji(for: day) != nil ? {
                    DayMarkStore.shared.clear(day: day)
                    markPickerDay = nil
                } : nil
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                navigate(to: MonthGridModel.addMonths(-1, to: displayedMonth, calendar: cal))
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.ink.opacity(0.6))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous month")

            Spacer(minLength: 0)

            Button {
                isJumpPickerPresented = true
            } label: {
                Text(MonthGridModel.title(for: displayedMonth))
                    .font(.DS.serif(size: 28, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                    .contentTransition(.numericText())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Jump to month")

            Spacer(minLength: 0)

            Button {
                navigate(to: MonthGridModel.addMonths(1, to: displayedMonth, calendar: cal))
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.ink.opacity(0.6))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next month")
        }
        .overlay(alignment: .trailing) {
            if !isDisplayingCurrentMonth {
                Button {
                    navigate(to: MonthGridModel.monthStart(containing: .now, calendar: cal))
                } label: {
                    Text("Today")
                        .font(.DS.sans(size: 12, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.DS.sageDeep.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .offset(y: 34)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: isDisplayingCurrentMonth)
    }

    private var isDisplayingCurrentMonth: Bool {
        displayedMonth == MonthGridModel.monthStart(containing: .now, calendar: cal)
    }

    private func navigate(to month: Date) {
        guard month != displayedMonth else { return }
        slideDirection = month > displayedMonth ? 1 : -1
        withAnimation(.snappy(duration: 0.32)) {
            displayedMonth = month
        }
    }

    // MARK: - Weekday row

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(MonthGridModel.weekdaySymbols(calendar: cal).enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.DS.sans(size: 11, weight: .semibold))
                    .foregroundStyle(Color.DS.fg2)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Month grid

    private var monthGrid: some View {
        let cells = MonthGridModel.cells(forMonthContaining: displayedMonth, calendar: cal)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return ZStack(alignment: .top) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(height: 56)
                    }
                }
            }
            .id(displayedMonth)
            .transition(.asymmetric(
                insertion: .move(edge: slideDirection > 0 ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: slideDirection > 0 ? .leading : .trailing).combined(with: .opacity)
            ))

            if MonthSummaryStore.shared.isLoading(month: displayedMonth) {
                LoadingBar()
                    .padding(.horizontal, 2)
                    .offset(y: -4)
                    .transition(.opacity)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .gesture(monthSwipe)
        .animation(.easeOut(duration: 0.15), value: MonthSummaryStore.shared.isLoading(month: displayedMonth))
    }

    /// Horizontal month paging with strict horizontal-dominance so
    /// vertical scrolling in the outer ScrollView stays untouched —
    /// same guard the timeline's day-swipe uses.
    private var monthSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.5, abs(dx) > 40 else { return }
                navigate(to: MonthGridModel.addMonths(dx < 0 ? 1 : -1, to: displayedMonth, calendar: cal))
            }
    }

    private func dayCell(_ day: Date) -> some View {
        let normalized = cal.startOfDay(for: day)
        let isToday = cal.isDateInToday(day)
        let types = MonthSummaryStore.shared.types(for: normalized)
        let emoji = DayMarkStore.shared.emoji(for: normalized)
        let hasActivity = !types.isEmpty

        return Button {
            onOpenDay(normalized)
        } label: {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.DS.sans(size: 14, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? Color.DS.sageDeep : Color.DS.ink.opacity(hasActivity ? 0.95 : 0.65))
                dotsRow(types)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hasActivity ? Color.DS.bg2 : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isToday ? Color.DS.sage : (hasActivity ? Color.DS.border1 : Color.clear),
                        lineWidth: isToday ? 1.5 : 0.5
                    )
            )
            .overlay(alignment: .topTrailing) {
                if let emoji {
                    Text(emoji)
                        .font(.system(size: 11))
                        .offset(x: 2, y: -3)
                }
            }
            .scaleEffect(pressingDay == normalized ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.12), value: pressingDay == normalized)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(for: day, types: types, emoji: emoji, isToday: isToday))
        .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 50) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            markPickerDay = normalized
            pressingDay = nil
        } onPressingChanged: { isPressing in
            if isPressing, pressingDay != normalized {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            }
            pressingDay = isPressing ? normalized : nil
        }
    }

    /// Up to 4 type dots, ordered by the canonical `NoteType.allCases`
    /// order for a stable reading. Fixed row height so dotless cells
    /// keep the same vertical rhythm.
    private func dotsRow(_ types: Set<NoteType>) -> some View {
        let ordered = NoteType.allCases.filter(types.contains).prefix(4)
        return HStack(spacing: 3) {
            ForEach(Array(ordered), id: \.self) { type in
                Circle()
                    .fill(type.color)
                    .frame(width: 5, height: 5)
            }
        }
        .frame(height: 6)
    }

    private func accessibilityLabel(for day: Date, types: Set<NoteType>, emoji: String?, isToday: Bool) -> String {
        var parts: [String] = [day.formatted(.dateTime.weekday(.wide).month(.wide).day())]
        if isToday { parts.append("Today") }
        if !types.isEmpty {
            let names = NoteType.allCases.filter(types.contains).map(\.title)
            parts.append("Logged: \(names.joined(separator: ", "))")
        }
        if let emoji { parts.append("Marked \(emoji)") }
        parts.append("Double-tap to open this day")
        return parts.joined(separator: ". ")
    }

    // MARK: - Legend

    /// Compact legend of the types actually present in the displayed
    /// month — with 12 possible types, a full fixed legend is noise;
    /// this reads as "what filled my month."
    @ViewBuilder
    private var legend: some View {
        let monthData = MonthSummaryStore.shared.byMonth[displayedMonth] ?? [:]
        let present = monthData.values.reduce(into: Set<NoteType>()) { $0.formUnion($1) }
        let ordered = NoteType.allCases.filter(present.contains)
        if !ordered.isEmpty {
            FlowLayout(spacing: 12, rowSpacing: 8, alignment: .leading) {
                ForEach(ordered) { type in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(type.color)
                            .frame(width: 6, height: 6)
                        Text(type.title)
                            .font(.DS.sans(size: 11, weight: .regular))
                            .foregroundStyle(Color.DS.fg2)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Composite id for the month-load task — restarts on auth or month
/// change (same pattern as RootView's `TimelineLoadKey`).
private struct MonthLoadKey: Equatable {
    let userId: UUID?
    let month: Date
}

/// `Date` needs `Identifiable` for `.sheet(item:)` on the mark picker.
extension Date: @retroactive Identifiable {
    public var id: TimeInterval { timeIntervalSinceReferenceDate }
}

#Preview("Light") {
    CalendarScreen()
}

#Preview("Dark") {
    CalendarScreen().preferredColorScheme(.dark)
}
