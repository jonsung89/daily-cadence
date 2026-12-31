import SwiftUI

struct CalendarScreen: View {
    /// Host-provided navigation: land the user on the Today tab at
    /// this date. Mirrors `TimelineScreen.onOpenSettings`.
    var onOpenDay: (Date) -> Void = { _ in }

    @State private var displayedMonth = MonthGridModel.monthStart(containing: .now, calendar: .current)
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var awaitsDefaultDay = false
    @ScaledMetric(relativeTo: .body) private var cellHeight = 56.0
    @Namespace private var selectionMarker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// +1 when navigating forward (next month slides in from trailing),
    /// -1 backward. Drives the asymmetric slide transition.
    @State private var slideDirection: Int = 1
    /// Day whose emoji picker is up (long-press).
    @State private var markPickerDay: Date? = nil
    @State private var isJumpPickerPresented = false
    /// Day cell currently held down (scale feedback, mirrors week strip).
    @State private var pressingDay: Date? = nil

    /// Puts the day next to the month instead of under it.
    @State private var isWide = false

    private let cal = Calendar.current

    var body: some View {
        NavigationStack {
            month
                .navigationTitle(MonthGridModel.title(for: displayedMonth))
                .toolbar(removing: hasOwnHeader ? .title : nil)
                .navigationBarTitleDisplayMode(hasOwnHeader ? .inline : .automatic)
                .toolbar { toolbar }
        }
    }

    /// The month's name shares a line with the day's on a wide screen that's
    /// also tall. On a sideways iPhone it stays in the bar to save height.
    private var hasOwnHeader: Bool { isWide && verticalSizeClass != .compact }

    /// The month has a whole side to itself there.
    private var rowHeight: CGFloat {
        max(44, hasOwnHeader ? cellHeight * 1.2 : cellHeight)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(MonthGridModel.title(for: displayedMonth))
                .font(.DS.serif(size: 32, weight: .bold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            CalendarDayHeader(day: selectedDay, onOpenDay: onOpenDay)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var weeks: some View {
        VStack(spacing: 0) {
            weekdayRow
                .padding(.horizontal, 16)
                .padding(.top, 8)

            monthGrid
                .padding(.horizontal, 16)
                .padding(.top, 6)
        }
    }

    private var chosenDay: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 8) {
                CalendarDayPreview(day: selectedDay, showsHeader: !hasOwnHeader, onOpenDay: onOpenDay)
                GoalDayRows(day: selectedDay)
            }
            .id(selectedDay)
            .transition(reduceMotion ? .opacity : .offset(y: 8).combined(with: .opacity))
        }
        .padding(.horizontal, 16)
        .padding(.top, hasOwnHeader ? 8 : isWide ? 0 : 10)
        .padding(.bottom, 24)
    }

    private var month: some View {
        Group {
            if isWide {
                VStack(spacing: 0) {
                    if hasOwnHeader { header }
                    HStack(spacing: 0) {
                        ScrollView { weeks.padding(.bottom, 24) }
                        ScrollView { chosenDay }
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        weeks
                        chosenDay
                    }
                }
            }
        }
        .tracksWide($isWide)
        .background(Color.DS.bg1)
        .sensoryFeedback(.selection, trigger: selectedDay)
        .onChange(of: MonthSummaryStore.shared.byMonth[displayedMonth]) { _, summary in
            guard awaitsDefaultDay, summary != nil else { return }
            chooseDay(firstLoggedDay(in: displayedMonth) ?? displayedMonth)
        }
        .task(id: MonthLoadKey(
            userId: AuthStore.shared.currentUserId,
            month: displayedMonth
        )) {
            guard let userId = AuthStore.shared.currentUserId else { return }
            let month = displayedMonth
            await MonthSummaryStore.shared.load(userId: userId, month: month)
            guard !Task.isCancelled, displayedMonth == month else { return }
            if awaitsDefaultDay, !MonthSummaryStore.shared.isLoading(month: month) {
                chooseDay(firstLoggedDay(in: month) ?? month)
            }
            // Warm the neighbors so swipes render instantly.
            await MonthSummaryStore.shared.prefetch(
                userId: userId,
                month: MonthGridModel.addMonths(-1, to: month, calendar: cal)
            )
            guard !Task.isCancelled else { return }
            await MonthSummaryStore.shared.prefetch(
                userId: userId,
                month: MonthGridModel.addMonths(1, to: month, calendar: cal)
            )
        }
        .task(id: GoalLoadKey(month: displayedMonth, hasLoaded: GoalStore.shared.hasLoaded)) {
            await GoalStore.shared.loadMonth(containing: displayedMonth)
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

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !cal.isDateInToday(selectedDay) {
            ToolbarItem(placement: .topBarLeading) {
                Button("Today") {
                    if isDisplayingCurrentMonth {
                        chooseDay(cal.startOfDay(for: .now))
                    } else {
                        navigate(to: MonthGridModel.monthStart(containing: .now, calendar: cal))
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Jump to month", systemImage: "calendar") { isJumpPickerPresented = true }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Previous month", systemImage: "chevron.left") {
                navigate(to: MonthGridModel.addMonths(-1, to: displayedMonth, calendar: cal))
            }
            Button("Next month", systemImage: "chevron.right") {
                navigate(to: MonthGridModel.addMonths(1, to: displayedMonth, calendar: cal))
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) { ProfileButton() }
    }

    private var isDisplayingCurrentMonth: Bool {
        displayedMonth == MonthGridModel.monthStart(containing: .now, calendar: cal)
    }

    private func navigate(to month: Date) {
        guard month != displayedMonth else { return }
        slideDirection = month > displayedMonth ? 1 : -1
        let today = cal.startOfDay(for: .now)
        let containsToday = cal.isDate(today, equalTo: month, toGranularity: .month)
        let firstLogged = containsToday ? nil : firstLoggedDay(in: month)
        awaitsDefaultDay = !containsToday && firstLogged == nil && MonthSummaryStore.shared.byMonth[month] == nil
        withAnimation(selectionAnimation) {
            displayedMonth = month
            selectedDay = containsToday ? today : (firstLogged ?? month)
        }
    }

    private var selectionAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.32)
    }

    private func firstLoggedDay(in month: Date) -> Date? {
        MonthGridModel.cells(forMonthContaining: month, calendar: cal)
            .compactMap { $0 }
            .first { !loggedTypes(for: $0).isEmpty }
    }

    private func loggedTypes(for day: Date) -> Set<NoteType> {
        let timeline = TimelineStore.shared
        if day == timeline.selectedDate, timeline.hasLoaded || !timeline.notes.isEmpty {
            return Set(timeline.notes.map(\.type))
        }
        if let notes = timeline.notesByDay[day] { return Set(notes.map(\.type)) }
        return MonthSummaryStore.shared.types(for: day)
    }

    private func chooseDay(_ day: Date) {
        awaitsDefaultDay = false
        guard selectedDay != day else { return }
        withAnimation(selectionAnimation) {
            selectedDay = day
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
                        Color.clear.frame(height: rowHeight)
                    }
                }
            }
            .id(displayedMonth)
            .transition(reduceMotion ? .opacity : .asymmetric(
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
        // Room for the outline of the days at the edges.
        .padding(1)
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
        let types = loggedTypes(for: normalized)
        let emoji = DayMarkStore.shared.emoji(for: normalized)
        let hasActivity = !types.isEmpty
        let isSelected = selectedDay == normalized

        return Button {
            chooseDay(normalized)
        } label: {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.DS.sans(size: 14, weight: isSelected || isToday ? .bold : .medium))
                    .foregroundStyle(isSelected || isToday ? Color.DS.sageDeep : Color.DS.ink.opacity(hasActivity ? 0.95 : 0.65))
                dotsRow(types)
                if !GoalStore.shared.goals.isEmpty { GoalDayMarks(day: normalized) }
            }
            .frame(maxWidth: .infinity)
            .frame(height: rowHeight)
            .background {
                if isSelected {
                    let fill = RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.DS.sageSoft)
                    if reduceMotion {
                        fill.transition(.opacity)
                    } else {
                        fill.matchedGeometryEffect(id: displayedMonth, in: selectionMarker)
                    }
                }
            }
            .background {
                if hasActivity {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.DS.bg2)
                }
            }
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
            .scaleEffect(!reduceMotion && pressingDay == normalized ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.12), value: pressingDay == normalized)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(for: day, types: types, emoji: emoji, isToday: isToday))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Shows notes for this day.")
        .accessibilityAction(named: "Mark this day") { markPickerDay = normalized }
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
        if let goals = GoalDayMarks.spoken(for: day) { parts.append(goals) }
        if let emoji { parts.append("Marked \(emoji)") }
        return parts.joined(separator: ". ")
    }
}

/// Composite id for the month-load task — restarts on auth or month
/// change (same pattern as RootView's `TimelineLoadKey`).
private struct MonthLoadKey: Equatable {
    let userId: UUID?
    let month: Date
}

/// Older months are only worth asking for once the goals are known.
/// Asks for a month's goal days again once the goals are here.
struct GoalLoadKey: Equatable {
    let month: Date
    let hasLoaded: Bool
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
