import SwiftUI

/// Looking back at a year of goals, and moving on to the next island.
struct YearReviewScreen: View {
    let year: Int
    /// The year to move on to, when this one just ended.
    let next: Int?
    /// Moves on with these goals. False when that needs a connection.
    let onSail: (Set<UUID>) async -> Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let review = self.review
        return NavigationStack {
            ScrollView {
                if let review {
                    VStack(alignment: .leading, spacing: 16) {
                        counts(review)
                        if review.total > 0 { months(review) }
                        ForEach(review.lines) { line($0, island: review.island) }
                        built(review.island)
                    }
                    .padding(16)
                }
            }
            .background(Color.DS.bg1)
            .navigationTitle("Your \(String(year))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if let next {
                    NewYearFooter(note: review?.island.challengeMonths.isEmpty == false ? "Ongoing challenges come with you. You can visit this island anytime." : "You can visit this island anytime.") {
                        NavigationLink {
                            NewYearGoals(year: next) { coming in
                                guard await onSail(coming) else { return false }
                                dismiss()
                                return true
                            }
                        } label: {
                            NewYearButtonLabel("Choose goals for \(String(next))")
                        }
                    }
                }
            }
        }
    }

    private var review: YearReview? {
        guard let island = IslandStore.shared.islands.first(where: { $0.year == year }), let end = CalendarDay("\(year + 1)-01-01") else { return nil }
        var reviewed = island
        let store = ChallengeStore.shared
        if !island.isFinished, store.ready, !island.challengeMonths.isEmpty {
            // January checks made before sailing belong to the new year.
            let goals = GoalStore.shared
            let known = Set(island.plots.map(\.goalId))
            reviewed.update(counts: goals.counts(from: island.start, to: end), goals: goals.goals.filter { known.contains($0.id) },
                            challenges: .init(store, island: island, end: end))
        }
        let monthly = GoalStore.shared.monthly(from: reviewed.start, to: end)
        return reviewed.review(monthly: monthly, goals: GoalStore.shared.goals)
    }

    private func counts(_ review: YearReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(review.island.name) island").font(.DS.sans(size: 17, weight: .semibold)).foregroundStyle(Color.DS.ink)
            HStack(alignment: .top) {
                ForEach(YearReview.counts(review.island), id: \.label) { count in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(count.number)").font(.DS.sans(size: 26, weight: .semibold)).foregroundStyle(Color.DS.ink)
                        Text(count.label).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    private func months(_ review: YearReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(review.fullestMonth.map { "\(Calendar.current.standaloneMonthSymbols[$0 - 1]) was your fullest month" } ?? "Month by month")
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            MonthBars(months: review.months, color: Color.DS.sage, height: 72, showsLabels: true)
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func line(_ line: YearReview.Line, island: Island) -> some View {
        let challenge = ChallengeStore.shared.challenges.first { $0.id == line.id }
        let isChallenge = island.challengeMonths[line.id.uuidString] != nil
        let title = isChallenge ? challenge?.name ?? "Past challenge" : line.goal?.name ?? "A goal you've moved on from"
        let one = isChallenge ? "task" : line.goal?.unit.one ?? "day"
        let many = isChallenge ? "tasks" : line.goal?.unit.many ?? "days"
        return HStack(spacing: 12) {
            if isChallenge {
                Image(systemName: "flag.fill").foregroundStyle(challenge?.color.accent ?? Color.DS.sage)
            } else {
                GoalIcon(symbol: line.goal?.symbol ?? "leaf", color: line.color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                Text("\(line.total) \(line.total == 1 ? one : many)")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
            Spacer(minLength: 8)
            MonthBars(months: line.months, color: challenge?.color.accent ?? line.color.main, height: 30).frame(width: 96)
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func built(_ island: Island) -> some View {
        if !island.built.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("What you built").font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                    ForEach(island.built, id: \.item) { built in
                        VStack(spacing: 4) {
                            IslandPicture(item: built.item, tint: built.tint, seed: island.seed)
                                .frame(width: 60, height: 60)
                                .background(Color.DS.sageSoft, in: .rect(cornerRadius: 12))
                            Text(built.item.name).font(.DS.sans(size: 12)).foregroundStyle(Color.DS.ink).lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(14)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
    }
}

/// Which goals go on to the next island. The rest are paused.
private struct NewYearGoals: View {
    let year: Int
    let onSail: (Set<UUID>) async -> Bool

    @State private var sailing: Task<Void, Never>?
    @State private var hasFailed = false
    /// The ones turned off. New goals aren't in it, so they come along.
    @State private var staying: Set<UUID> = Set(GoalStore.shared.paused.map(\.id))
    @State private var isAdding = false

    var body: some View {
        let goals = GoalStore.shared.goals
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !goals.isEmpty {
                    Text("Which ones are coming with you?")
                        .font(.DS.body)
                        .foregroundStyle(Color.DS.ink)
                        .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(goals) { goal in
                            row(goal)
                            if goal.id != goals.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
                }
                Button { isAdding = true } label: {
                    Label("Add a new goal", systemImage: "plus")
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .padding(.horizontal, 14)
                        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
                        .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .readableWidth()
        }
        .background(Color.DS.bg1)
        .navigationTitle("Goals for \(String(year))")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            NewYearFooter(note: note(goals)) {
                Button { sail(with: Set(goals.map(\.id)).subtracting(staying)) } label: {
                    NewYearButtonLabel("Sail to \(String(year))", isWorking: sailing != nil)
                }
                .disabled(sailing != nil)
            }
        }
        // Closing it calls it off.
        .onDisappear { sailing?.cancel() }
        .sheet(isPresented: $isAdding) { NewGoalSheet() }
    }

    private func sail(with coming: Set<UUID>) {
        hasFailed = false
        sailing = Task {
            hasFailed = !(await onSail(coming)) && !Task.isCancelled
            sailing = nil
        }
    }

    private func row(_ goal: Goal) -> some View {
        let isComing = !staying.contains(goal.id)
        return Toggle(isOn: Binding(get: { isComing }, set: { if $0 { staying.remove(goal.id) } else { staying.insert(goal.id) } })) {
            HStack(spacing: 12) {
                GoalIcon(symbol: goal.symbol, color: goal.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.name).font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink)
                    Text(goal.schedule()).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
                }
            }
            .opacity(isComing ? 1 : 0.5)
        }
        .tint(Color.DS.sage)
        .padding(.vertical, 10)
    }

    private func note(_ goals: [Goal]) -> String {
        if hasFailed { return "Couldn't get your latest goals and challenges. Check your connection and try again." }
        if goals.isEmpty { return "You can add a goal anytime." }
        let pausing = goals.count { !$0.isPaused && staying.contains($0.id) }
        switch pausing {
        case 0: return staying.isEmpty ? "All your goals are coming along." : "You can bring a paused goal back anytime."
        case 1: return "1 goal will be paused. You can bring it back anytime."
        default: return "\(pausing) goals will be paused. You can bring them back anytime."
        }
    }
}

/// The button at the bottom, with a line under it.
private struct NewYearFooter<Action: View>: View {
    let note: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 6) {
            action.buttonStyle(.plain)
            Text(note)
                .font(.DS.sans(size: 13))
                .foregroundStyle(Color.DS.fg2)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

private struct NewYearButtonLabel: View {
    let title: String
    var isWorking = false
    init(_ title: String, isWorking: Bool = false) { (self.title, self.isWorking) = (title, isWorking) }

    var body: some View {
        Text(title)
            .opacity(isWorking ? 0 : 1)
            .overlay { if isWorking { ProgressView().tint(Color.DS.fgOnAccent) } }
            .font(.DS.sans(size: 16, weight: .semibold))
            .foregroundStyle(Color.DS.fgOnAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.DS.sage, in: .capsule)
            .contentShape(.capsule)
    }
}

/// Twelve small bars, January first.
private struct MonthBars: View {
    let months: [Int]
    let color: Color
    let height: CGFloat
    var showsLabels = false

    var body: some View {
        let most = max(1, months.max() ?? 1)
        HStack(alignment: .bottom, spacing: showsLabels ? 6 : 2) {
            ForEach(months.indices, id: \.self) { month in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(months[month] > 0 ? color : Color.DS.border1)
                        .frame(height: months[month] > 0 ? max(4, height * CGFloat(months[month]) / CGFloat(most)) : 3)
                    if showsLabels {
                        Text(Calendar.current.veryShortStandaloneMonthSymbols[month]).font(.DS.sans(size: 10)).foregroundStyle(Color.DS.fg2)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height + (showsLabels ? 18 : 0), alignment: .bottom)
        .accessibilityHidden(true)
    }
}

extension Island {
    func review(monthly: [UUID: [CalendarDay: Int]], goals: [Goal]) -> YearReview {
        var monthly = monthly
        for (key, months) in challengeMonths {
            guard let id = UUID(uuidString: key) else { continue }
            for (date, count) in months {
                if let day = CalendarDay(date), (1...12).contains(day.month), day.year <= year {
                    monthly[id, default: [:]][day] = count
                }
            }
        }
        return YearReview(island: self, monthly: monthly, goals: goals)
    }
}
