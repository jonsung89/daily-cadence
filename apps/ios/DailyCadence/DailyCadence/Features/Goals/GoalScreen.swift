import SwiftUI
import UserNotifications

/// One goal: how it's going, the last weeks, and its settings.
struct GoalScreen: View {
    let goalId: UUID
    let onOpenDay: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var isWide = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var notificationsAreOff = false

    private static let weeksShown = 5
    private var today: CalendarDay { CalendarDay(TimelineStore.shared.currentDay) }

    var body: some View {
        ScrollView {
            if let goal = GoalStore.shared.goal(goalId) {
                // With room, the weeks go beside the rest and it all fits without scrolling.
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                layout {
                    VStack(alignment: .leading, spacing: 16) {
                        summary(goal)
                        if goal.reminderMinutes != nil, notificationsAreOff { notificationsOff }
                        PickUpCard(goal: goal, today: today)
                        PlanCard(goal: goal, today: today)
                        if isWide { latest(goal) }
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        // Nothing to check off yet.
                        if goal.startNote(today: today) == nil { weeks(goal) }
                        if !isWide { latest(goal) }
                    }
                }
                .padding(16)
            }
        }
        .tracksWide($isWide)
        .background(Color.DS.bg1)
        .navigationTitle(GoalStore.shared.goal(goalId)?.name ?? "Goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { isEditing = true }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
        .sheet(isPresented: $isEditing) {
            if let goal = GoalStore.shared.goal(goalId) {
                NavigationStack {
                    GoalForm(goal: goal, isNew: false) { isEditing = false }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isEditing = false } }
                        }
                }
            }
        }
        .alert("Delete this goal?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) {
                GoalStore.shared.delete(goalId)
                dismiss()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("This can't be undone. Your notes stay. To take a break instead, pause it.")
        }
        .task(id: scenePhase) {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notificationsAreOff = status == .denied
        }
    }

    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            if let goal = GoalStore.shared.goal(goalId) {
                Button(goal.isPaused ? "Resume" : "Pause", systemImage: goal.isPaused ? "play" : "pause") {
                    GoalStore.shared.setPaused(!goal.isPaused, goalId)
                }
            }
            Button("Delete goal", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        }
    }

    private func summary(_ goal: Goal) -> some View {
        let store = GoalStore.shared
        let total = store.total(goalId), start = goal.startNote(today: today)
        return HStack(spacing: 16) {
            if goal.isPaused || start != nil {
                GoalIcon(symbol: goal.symbol, color: goal.color)
            } else {
                GoalRingButton(goal: goal, day: today) { GoalRing(goal: goal, day: today, size: 76) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(goal.isPaused ? "Paused" : start ?? "\(store.doneCount(goalId, inWeekOf: today)) of \(goal.target) this week")
                    .font(.DS.sans(size: 17, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                    .contentTransition(.numericText())
                Text(goal.schedule())
                if start == nil { Text(total == 0 ? "Not done yet" : total == 1 ? "Done once so far" : "Done \(total) times so far") }
                if let time = reminder(goal), !notificationsAreOff, !goal.isPaused { Text("Reminder at \(time)") }
            }
            .font(.DS.small)
            .foregroundStyle(Color.DS.fg2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    private func reminder(_ goal: Goal) -> String? {
        goal.reminderMinutes.flatMap {
            Calendar.current.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: .now)
        }?.formatted(date: .omitted, time: .shortened)
    }

    private var notificationsOff: some View {
        HStack {
            Text("Notifications are off, so reminders can't reach you.")
                .font(.DS.small)
                .foregroundStyle(Color.DS.ink)
            Spacer()
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(.DS.sans(size: 14, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    // MARK: - Last weeks

    private func weeks(_ goal: Goal) -> some View {
        let first = Goal.week(of: today.adding(-7 * (Self.weeksShown - 1)))[0]
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return VStack(alignment: .leading, spacing: 10) {
            heading("Last \(Self.weeksShown) weeks", "Tap a day to check it off.")
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(Array(MonthGridModel.weekdaySymbols(calendar: .current).enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.DS.sans(size: 11, weight: .semibold))
                            .foregroundStyle(Color.DS.fg2)
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(0..<(7 * Self.weeksShown), id: \.self) { dayCell(goal, first.adding($0)) }
                }
            }
            .padding(12)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            if goal.weekdays.isEmpty, let weekday = GoalStore.shared.favoriteWeekday(goalId) {
                Label("You do this most on \(Calendar.current.weekdaySymbols[weekday - 1])s.", systemImage: "sparkles")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
        }
    }

    private func dayCell(_ goal: Goal, _ day: CalendarDay) -> some View {
        let store = GoalStore.shared
        let completion = store.completion(goalId, on: day)
        let isFuture = day > today, isBefore = !goal.hasStarted(by: day)
        return Button {
            if completion?.noteId != nil {
                onOpenDay(day.date())
            } else if completion != nil {
                store.uncheck(goalId, on: day)
            } else {
                store.checkOff(goalId, on: day)
            }
        } label: {
            Text("\(day.day)")
                .font(.DS.sans(size: 13, weight: day == today ? .bold : .medium))
                .foregroundStyle(completion != nil ? Color.DS.fgOnAccent : isFuture || isBefore ? Color.DS.fg2.opacity(0.6) : Color.DS.ink)
                .frame(width: 34, height: 34)
                .background(completion != nil ? goal.color.main : .clear, in: .circle)
                .overlay {
                    if day == today || (isFuture && goal.isSet(for: day)) {
                        Circle().strokeBorder(goal.color.main, lineWidth: 1.5)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFuture || isBefore)
        .animation(.snappy(duration: 0.2), value: completion)
        .sensoryFeedback(.selection, trigger: completion != nil)
        .accessibilityLabel(day.date().formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(completion != nil ? "Done" : isFuture || isBefore ? "" : "Not done")
        .accessibilityHint(completion?.noteId != nil ? "Opens the day." : "")
    }

    // MARK: - Latest

    @ViewBuilder
    private func latest(_ goal: Goal) -> some View {
        let done = GoalStore.shared.latest(goalId, limit: 10)
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading("Latest")
                VStack(spacing: 0) {
                    ForEach(done, id: \.day) { item in
                        Button { onOpenDay(item.day.date()) } label: {
                            HStack {
                                Text(title(of: item))
                                    .foregroundStyle(Color.DS.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.day.date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                    .foregroundStyle(Color.DS.fg2)
                            }
                            .font(.DS.small)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if item != done.last { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            }
        }
    }

    private func title(of item: GoalCompletion) -> String {
        guard let id = item.noteId else { return "Checked off" }
        let title = TimelineStore.shared.findLoadedNote(by: id)?.timelineTitle ?? ""
        return title.isEmpty ? "Note" : title
    }

    private func heading(_ title: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2) }
        }
    }
}
