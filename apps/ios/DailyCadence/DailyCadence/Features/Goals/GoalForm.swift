import SwiftUI

/// How often, when to remind and what counts, for a new goal or one being
/// edited. Belongs inside a `NavigationStack`.
struct GoalForm: View {
    let isNew: Bool
    let onSaved: () -> Void

    @State private var goal: Goal
    @State private var usesSetDays: Bool
    /// Kept while the reminder is off, so turning it on again brings it back.
    @State private var reminderMinutes: Int
    @State private var isPlanning = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(goal: Goal, isNew: Bool, onSaved: @escaping () -> Void) {
        self.isNew = isNew
        self.onSaved = onSaved
        _goal = State(initialValue: goal)
        _usesSetDays = State(initialValue: !goal.weekdays.isEmpty)
        _reminderMinutes = State(initialValue: goal.reminderMinutes ?? 17 * 60 + 30)
    }

    /// January 1, for a goal that could wait for it. One that's going already
    /// can't.
    private var newYear: CalendarDay? { isNew || goal.startNote() != nil ? Goal.newYear() : nil }

    private var canSave: Bool {
        !goal.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!usesSetDays || !goal.weekdays.isEmpty)
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    GoalLookPicker(symbol: $goal.symbol, color: $goal.color)
                } label: {
                    HStack(spacing: 12) {
                        GoalIcon(symbol: goal.symbol, color: goal.color)
                        TextField("Name", text: $goal.name)
                            .font(.DS.sans(size: 17, weight: .semibold))
                            .submitLabel(.done)
                    }
                }
                .accessibilityHint("Changes the icon and color.")
            }
            .listRowBackground(Color.DS.bg2)

            Section("How often") {
                Picker("How often", selection: $usesSetDays) {
                    Text("Any days").tag(false)
                    Text("Pick the days").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                dayPicker.listRowSeparator(.hidden)
                Text(summary)
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
                    .contentTransition(.opacity)
            }
            .listRowBackground(Color.DS.bg2)

            if let newYear { startSection(newYear) }

            planSection

            Section {
                Toggle("Remind me", isOn: Binding(
                    get: { goal.reminderMinutes != nil },
                    set: { isOn in withAnimation { goal.reminderMinutes = isOn ? reminderMinutes : nil } }
                ))
                .tint(Color.DS.sage)
                if goal.reminderMinutes != nil {
                    FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                        ForEach(Self.times, id: \.title) { time in
                            EditorChoiceChip(time.title, isSelected: goal.reminderMinutes == time.minutes) {
                                setReminder(time.minutes)
                            }
                        }
                    }
                    .listRowSeparator(.hidden)
                    DatePicker("Time", selection: reminderTime, displayedComponents: .hourAndMinute)
                }
            } footer: {
                if goal.reminderMinutes != nil {
                    Text("Quiet on days you've already done it, and once your week is full.")
                }
            }
            .listRowBackground(Color.DS.bg2)

            Section {
                NavigationLink {
                    GoalSourcePicker(counts: $goal.counts)
                } label: {
                    LabeledContent("What counts", value: countsSummary)
                }
            } footer: {
                Text("You can always check it off yourself, or pick it on any note.")
            }
            .listRowBackground(Color.DS.bg2)
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.DS.bg1)
        .navigationTitle(isNew ? "New goal" : "Edit goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew && goal.startsOn == nil ? "Start" : "Save", action: save)
                    .disabled(!canSave)
            }
        }
    }

    // MARK: - Start

    private func startSection(_ newYear: CalendarDay) -> some View {
        Section("When to start") {
            Picker("When to start", selection: Binding(
                get: { goal.startsOn },
                set: { day in withAnimation(.easeOut(duration: 0.2)) { goal = goal.onSetDays(usesSetDays).starting(day).withWeekdays(goal.weekdays) } }
            )) {
                Text("Today").tag(CalendarDay?.none)
                Text(newYear.date().formatted(.dateTime.month(.wide).day())).tag(CalendarDay?.some(newYear))
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            Text(goal.startsOn == nil ? "It counts from today and keeps going into \(String(newYear.year))." : "It waits on your Goals tab. No reminders until then.")
                .font(.DS.small)
                .foregroundStyle(Color.DS.fg2)
                .contentTransition(.opacity)
        }
        .listRowBackground(Color.DS.bg2)
    }

    // MARK: - Plan

    private var planSection: some View {
        Section {
            Button { isPlanning = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: 17))
                        .foregroundStyle(goal.color.main)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.plan == nil ? "Want a plan?" : "Your plan").foregroundStyle(Color.DS.ink)
                        Text(goal.plan.map { $0.weeks == 1 ? "1 week" : "\($0.weeks) weeks" } ?? PlanQuestions.find(goal.preset)?.pitch ?? "Break it into steps, week by week")
                            .font(.DS.small)
                            .foregroundStyle(Color.DS.fg2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.DS.fg2.opacity(0.6))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // How long a plan's steps are depends on how many days there are.
            .disabled(usesSetDays && goal.weekdays.isEmpty)
            if goal.plan != nil {
                Button("Remove plan", role: .destructive) { withAnimation { goal.plan = nil } }
            }
        }
        .listRowBackground(Color.DS.bg2)
        .navigationDestination(isPresented: $isPlanning) {
            PlanQuestionsScreen(goal: goal.onSetDays(usesSetDays)) { planned in
                let picked = goal.weekdays
                if planned.reminderMinutes != goal.reminderMinutes, let minutes = planned.reminderMinutes { reminderMinutes = minutes }
                goal = planned
                // Still there when switching back to picked days.
                goal.weekdays = picked
                isPlanning = false
            }
        }
    }

    // MARK: - Days

    private var dayPicker: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: dynamicTypeSize.isAccessibilitySize ? 4 : 7)
        return LazyVGrid(columns: columns, spacing: 6) {
            if usesSetDays {
                ForEach(Goal.ordered(1...7), id: \.self) { weekday in
                    circle(
                        Calendar.current.veryShortStandaloneWeekdaySymbols[weekday - 1],
                        label: Calendar.current.weekdaySymbols[weekday - 1],
                        isOn: goal.weekdays.contains(weekday)
                    ) {
                        if goal.weekdays.remove(weekday) == nil { goal.weekdays.insert(weekday) }
                    }
                }
            } else {
                ForEach(1...7, id: \.self) { count in
                    circle("\(count)", label: count == 1 ? "1 day a week" : "\(count) days a week",
                           isOn: goal.timesPerWeek == count) { goal.timesPerWeek = count }
                }
            }
        }
    }

    private func circle(_ title: String, label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        GoalDayCircle(title: title, label: label, color: goal.color, isOn: isOn, action: action)
    }

    private var summary: String {
        if usesSetDays, goal.weekdays.isEmpty { return "Pick at least one day." }
        return goal.onSetDays(usesSetDays).schedule()
    }

    // MARK: - Reminder

    private static let times: [(title: String, minutes: Int)] = [
        ("Morning", 7 * 60 + 30), ("Midday", 12 * 60 + 15), ("After work", 17 * 60 + 30), ("Evening", 20 * 60 + 30),
    ]

    private func setReminder(_ minutes: Int) {
        reminderMinutes = minutes
        goal.reminderMinutes = minutes
    }

    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: reminderMinutes / 60, minute: reminderMinutes % 60, second: 0, of: .now
                ) ?? .now
            },
            set: { date in
                let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                setReminder((time.hour ?? 0) * 60 + (time.minute ?? 0))
            }
        )
    }

    // MARK: - What counts

    private var countsSummary: String {
        let picked = GoalSource.allCases.filter(goal.counts.contains)
        switch picked.count {
        case 0: return "When you check it off"
        case 1: return picked[0].title
        default: return "\(picked[0].title) and \(picked.count - 1) more"
        }
    }

    // MARK: - Saving

    private func save() {
        guard canSave else { return }
        let saved = goal.onSetDays(usesSetDays)
        GoalStore.shared.save(saved)
        if saved.reminderMinutes != nil {
            Task {
                // Asks the first time only. Without it the goal works, just quietly.
                if await LocalReminderScheduler.shared.requestPermissionIfNeeded() {
                    GoalReminderScheduler.shared.refreshSoon()
                }
            }
        }
        onSaved()
    }
}

/// One of the seven circles for how many days, or which ones.
struct GoalDayCircle: View {
    let title: String
    let label: String
    let color: GoalColor
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(isOn ? Color.DS.fgOnAccent : Color.DS.ink)
                .frame(width: 38, height: 38)
                .background(isOn ? color.main : Color.DS.bg1, in: .circle)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct GoalSourcePicker: View {
    @Binding var counts: Set<GoalSource>

    var body: some View {
        List {
            Section {
                ForEach(GoalSource.allCases) { source in
                    Button {
                        if counts.remove(source) == nil { counts.insert(source) }
                    } label: {
                        HStack {
                            Text(source.title).foregroundStyle(Color.DS.ink)
                            Spacer()
                            if counts.contains(source) {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.DS.sageDeep)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(counts.contains(source) ? .isSelected : [])
                }
            } footer: {
                Text("These count by themselves when you add them. Workouts from Apple Health do too. A goal counts once a day.")
            }
            .listRowBackground(Color.DS.bg2)
        }
        .scrollContentBackground(.hidden)
        .background(Color.DS.bg1)
        .navigationTitle("What counts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GoalLookPicker: View {
    @Binding var symbol: String
    @Binding var color: GoalColor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
                    ForEach(GoalColor.allCases) { option in
                        Button { color = option } label: {
                            Circle().fill(option.main)
                                .frame(width: 34, height: 34)
                                .padding(4)
                                .overlay { if color == option { Circle().strokeBorder(option.main, lineWidth: 2) } }
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(color == option ? .isSelected : [])
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                    ForEach(GoalPreset.symbols, id: \.self) { option in
                        Button { symbol = option } label: {
                            Image(systemName: option)
                                .font(.system(size: 20))
                                .foregroundStyle(symbol == option ? color.main : Color.DS.ink)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(symbol == option ? color.soft : Color.DS.bg2, in: .rect(cornerRadius: 12))
                        }
                        .accessibilityAddTraits(symbol == option ? .isSelected : [])
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(16)
        }
        .background(Color.DS.bg1)
        .navigationTitle("Icon and color")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: symbol)
        .sensoryFeedback(.selection, trigger: color)
    }
}
