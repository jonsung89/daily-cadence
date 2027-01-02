import SwiftUI

/// The Goals tab: every goal with its week, and a way to start one.
struct GoalsScreen: View {
    /// Opens a day on Today.
    var onOpenDay: (Date) -> Void = { _ in }
    /// A goal to open, set from outside this tab.
    @Binding var openedGoal: UUID?

    /// A challenge to open, set from outside this tab.
    @Binding var openedChallenge: UUID?

    @State private var path = NavigationPath()
    @State private var isAdding = false
    @State private var showsIsland = false
    @Namespace private var zoom
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var width: CGFloat = 0
    /// How tall the goals are, so the panel is no taller than it needs to be.
    @State private var pageHeight: CGFloat = .infinity
    /// Picked on the empty page, where the ideas are shown right away.
    @State private var picked: Goal?

    init(
        onOpenDay: @escaping (Date) -> Void = { _ in },
        openedGoal: Binding<UUID?>,
        openedChallenge: Binding<UUID?> = .constant(nil)
    ) {
        self.onOpenDay = onOpenDay
        _openedGoal = openedGoal
        _openedChallenge = openedChallenge
    }

    private var today: CalendarDay { CalendarDay(TimelineStore.shared.currentDay) }

    var body: some View {
        let store = GoalStore.shared
        NavigationStack(path: $path) {
            ZStack(alignment: .topTrailing) {
                if floatsOnIsland { island }
                page
                    .frame(maxHeight: floatsOnIsland ? pageHeight : .infinity)
                    .modifier(Floating(isOn: floatsOnIsland))
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .background(Color.DS.bg1)
            // The tab bar already says Goals, and a big title would sit on the sky.
            .toolbarTitleDisplayMode(floatsOnIsland ? .inline : .large)
            .navigationTitle(floatsOnIsland ? "" : "Goals")
            .toolbar {
                if floatsOnIsland, verticalSizeClass == .compact, !IslandStore.shared.isWaiting, let island = IslandStore.shared.shown {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("\(island.name) island") { showsIsland = true }
                    }
                }
                if !store.goals.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New goal", systemImage: "plus") { isAdding = true }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ProfileToolbarItem()
            }
            .navigationDestination(for: UUID.self) { id in
                GoalScreen(goalId: id, onOpenDay: onOpenDay)
            }
            .navigationDestination(for: ChallengeRoute.self) { route in
                ChallengeDestination(route: route)
            }
        }
        // Going to another tab also hides setup, so only its page leaving drops the board made there.
        .onChange(of: path) { old, new in
            if new.count <= old.count { VisionBoardStore.shared.discardDrafts() }
        }
        .environment(\.challengeNavigator, .init(open: { path.append($0) }, replaceAll: replaceChallengePath))
        .onChange(of: openedGoal, initial: true) { _, id in
            guard let id else { return }
            openGoal(id)
            openedGoal = nil
        }
        .onChange(of: openedChallenge, initial: true) { _, id in
            guard let id else { return }
            showsIsland = false
            replaceChallengePath(.day(id))
            openedChallenge = nil
        }
        .fullScreenCover(isPresented: $showsIsland) {
            IslandScreen(onOpenGoal: openGoal)
                .navigationTransition(.zoom(sourceID: "island", in: zoom))
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $isAdding) { NewGoalSheet() }
        .sheet(item: $picked) { goal in
            NavigationStack {
                GoalForm(goal: goal, isNew: true) { picked = nil }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picked = nil } }
                    }
            }
        }
    }

    private func openGoal(_ id: UUID) {
        path = NavigationPath([id])
    }

    private func replaceChallengePath(_ route: ChallengeRoute?) {
        path = NavigationPath(route.map { [$0] } ?? [])
    }

    private var page: some View {
        let store = GoalStore.shared
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.loadFailed, store.goals.isEmpty { failed }
                if AppPreferencesStore.shared.showsIsland, !isWide { island }
                ChallengesSection()
                if store.goals.isEmpty { empty } else { goals }
            }
            .pagePadding()
            .padding(.vertical, floatsOnIsland ? 16 : 8)
            .readableWidth()
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { pageHeight = $0 }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            guard let userId = AuthStore.shared.currentUserId else { return }
            // Its own task: pulling the list away mustn't cancel it.
            await Task {
                async let challenges = ChallengeStore.shared.loadLatest()
                await store.load(userId: userId)
                _ = await challenges
                await IslandStore.shared.retry()
            }.value
        }
    }

    private struct Floating: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn { content.islandPanel() } else { content }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What would you like to do more of?")
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            GoalIdeas { picked = $0 }
        }
    }

    private var failed: some View {
        HStack {
            Text("Couldn't load your goals.")
                .font(.DS.small)
                .foregroundStyle(Color.DS.ink)
            Spacer()
            Button("Try again") { Task {
                await GoalStore.shared.retry()
                await IslandStore.shared.retry()
            } }
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 12))
    }

    private var isWide: Bool { WideLayout.hasRoomForTwo(width) }

    /// On a wide screen the island fills the page and the goals float over it.
    private var floatsOnIsland: Bool {
        isWide && AppPreferencesStore.shared.showsIsland && IslandStore.shared.shown != nil
    }

    private var island: some View {
        IslandCard(fillsScreen: isWide, coveredSide: isWide ? WideLayout.panelShare(of: width) : 0) { showsIsland = true }
            .matchedTransitionSource(id: "island", in: zoom)
    }

    private var goals: some View {
        let store = GoalStore.shared
        return VStack(alignment: .leading, spacing: 16) {
            Text("Your goals")
                .font(.DS.serif(size: 21, weight: .bold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            let active = store.active(on: today), upcoming = store.upcoming
            if !active.isEmpty {
                VStack(spacing: 8) { ForEach(active) { row($0) } }
            }
            if !upcoming.isEmpty { group("Coming up", upcoming) }
            Button { isAdding = true } label: {
                Label("New goal", systemImage: "plus")
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.DS.border2, style: .init(lineWidth: 1, dash: [5, 4])) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !store.paused.isEmpty { group("Paused", store.paused) }
        }
    }

    private func group(_ title: String, _ goals: [Goal]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(goals) { row($0) }
        }
    }

    private func row(_ goal: Goal) -> some View {
        let start = goal.startNote(today: today)
        return HStack(spacing: 12) {
            if goal.isPaused || start != nil {
                GoalIcon(symbol: goal.symbol, color: goal.color).opacity(goal.isPaused ? 0.6 : 1)
            } else {
                GoalRingButton(goal: goal, day: today, onOpen: { openGoal($0.id) }) {
                    GoalRing(goal: goal, day: today, size: 46)
                        .frame(minWidth: 46, minHeight: 46)
                        .contentShape(Rectangle())
                }
            }
            NavigationLink(value: goal.id) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(goal.name)
                            .font(.DS.sans(size: 16, weight: .semibold))
                            .foregroundStyle(Color.DS.ink)
                        Text(goal.isPaused ? goal.schedule() : start ?? goal.schedule())
                            .font(.DS.sans(size: 13))
                            .foregroundStyle(Color.DS.fg2)
                        if !goal.isPaused, start == nil { GoalWeekDots(goal: goal, day: today) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.DS.fg2)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }
}

/// Seven dots for the days of a week, filled on the days it was done and
/// outlined on set days still to come.
struct GoalWeekDots: View {
    let goal: Goal
    let day: CalendarDay

    var body: some View {
        let days = Goal.week(of: day)
        HStack(spacing: 5) {
            ForEach(days, id: \.self) { item in
                let isDone = GoalStore.shared.isDone(goal.id, on: item)
                Circle()
                    .fill(isDone ? goal.color.main : goal.color.soft)
                    .overlay {
                        if !isDone, item >= day, goal.isSet(for: item) {
                            Circle().strokeBorder(goal.color.main, lineWidth: 1.5)
                        }
                    }
                    .frame(width: 9, height: 9)
            }
        }
        .animation(.easeOut(duration: 0.2), value: days.map { GoalStore.shared.isDone(goal.id, on: $0) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(GoalStore.shared.doneCount(goal.id, inWeekOf: day)) of \(goal.target) this week")
    }
}
