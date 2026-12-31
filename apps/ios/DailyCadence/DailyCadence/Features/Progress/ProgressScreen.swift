import SwiftUI

/// Looks back, with or without a goal. It only shows what's been logged, so
/// someone who never lifts doesn't see Strength.
struct ProgressScreen: View {
    /// Goes to the Timeline on that day.
    var onOpenDay: (Date) -> Void = { _ in }
    var onOpenGoal: (Goal) -> Void = { _ in }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var isWide = false

    private struct Tile: Identifiable {
        let topic: ProgressTopic
        let value: String
        let detail: String
        /// What its history opens on.
        var span = LookBack.Span.month
        var id: ProgressTopic { topic }
    }

    var body: some View {
        NavigationStack {
            let active = GoalStore.shared.active(on: CalendarDay(TimelineStore.shared.currentDay)), logged = LoggedCard.all(goals: active)
            // A goal about books or runs is a line on their card.
            let goals = active.filter { goal in !logged.contains { $0.goals.contains(goal) } }
            let tiles = tiles, hasStrength = !StrengthCard.exercises().isEmpty
            ScrollView {
                // Next to each other, everything fits without scrolling.
                let isSplit = isWide && hasStrength && !tiles.isEmpty && !typeSize.isAccessibilitySize
                let top = isSplit ? AnyLayout(HStackLayout(alignment: .top, spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                VStack(alignment: .leading, spacing: 14) {
                    if !logged.isEmpty { cards(logged) }
                    if !goals.isEmpty { GoalCharts(goals: goals, isWide: isWide, onOpen: onOpenGoal) }
                    top {
                        if hasStrength { StrengthCard(onOpenDay: onOpenDay) }
                        if !tiles.isEmpty {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : isWide && !isSplit ? 3 : 2), spacing: 12) {
                                ForEach(tiles) { tile($0) }
                            }
                        }
                    }
                    if tiles.isEmpty, !hasStrength, goals.isEmpty, logged.isEmpty { nothingYet }
                    health
                }
                .pagePadding()
                .padding(.vertical, 16)
            }
            .tracksWide($isWide)
            .background(Color.DS.bg1)
            .navigationTitle("Progress")
            .toolbar { ProfileToolbarItem() }
            .refreshable { await load(force: true) }
            .task(id: AuthStore.shared.currentUserId) { await load() }
            .onChange(of: scenePhase) { if scenePhase == .active { Task { await load() } } }
        }
    }

    private func load(force: Bool = false) async {
        guard let userId = AuthStore.shared.currentUserId else { return }
        // Side by side: a slow Health never holds up the notes.
        async let health: Void = {
            #if DEBUG
            await HealthDevSeeder.seedIfNeeded()
            #endif
            await HealthStore.shared.refreshConnection()
            await HealthStore.shared.loadYear(force: force)
            await HealthStore.shared.refresh()
        }()
        await ProgressStore.shared.load(userId: userId, force: force)
        // Someone else may have signed in meanwhile, and loading would open the
        // last person's exercises.
        if ExerciseStore.shared.needsLoad, AuthStore.shared.currentUserId == userId { await ExerciseStore.shared.load(userId: userId) }
        await health
    }

    // MARK: What was logged

    private func cards(_ cards: [LoggedCard]) -> some View {
        let columns = isWide && cards.count > 1 && !typeSize.isAccessibilitySize ? 2 : 1
        return HStack(alignment: .top, spacing: 14) {
            ForEach(0..<columns, id: \.self) { column in
                VStack(spacing: 14) {
                    ForEach(cards.indices.filter { $0 % columns == column }, id: \.self) {
                        LoggedCardView(card: cards[$0], onOpenDay: onOpenDay, onOpenGoal: onOpenGoal)
                    }
                }
            }
        }
    }

    // MARK: Tiles

    private var tiles: [Tile] {
        let store = ProgressStore.shared, year = HealthStore.shared.year, today = TimelineStore.shared.currentDay
        return ProgressTopic.allCases.compactMap { topic in
            if topic == .books { return books }
            let days = store.days(topic, health: year)
            guard let comparison = LookBack.compare(days, isCount: topic.isCount, includesToday: topic.includesToday, today: today) else {
                // Nothing this month, but its history is still worth opening.
                guard let latest = LookBack.latest(days, includesToday: topic.includesToday, today: today) else { return nil }
                let value = switch topic {
                case .writing: "0 of 30"
                case .workouts: "0 in 30 days"
                default: "Nothing lately"
                }
                return Tile(topic: topic, value: value, detail: "Last entry in \(latest.day.formatted(.dateTime.month(.wide).year()))", span: latest.span)
            }
            switch topic {
            case .mood:
                let title = LookBack.moodTitle(LookBack.recent(days, today: today)) ?? topic.text(comparison.now)
                return Tile(topic: topic, value: title, detail: store.moodPattern(health: year)?.text ?? topic.change(comparison))
            case .writing:
                return Tile(topic: topic, value: "\(Int(comparison.now)) of 30", detail: topic.change(comparison))
            case .workouts:
                return Tile(topic: topic, value: "\(Int(comparison.now)) in 30 days", detail: topic.change(comparison))
            default:
                return Tile(topic: topic, value: topic.text(comparison.now), detail: topic.change(comparison))
            }
        }
    }

    /// The one being read, until there's a finished one. Those have a card.
    private var books: Tile? {
        let notes = ProgressStore.shared.notes, now = Date.now
        guard LookBack.finished(notes, in: .distantPast..<now).isEmpty, let since = Calendar.current.date(byAdding: .month, value: -3, to: now),
              let book = LookBack.reading(notes, since: since).first else { return nil }
        return Tile(topic: .books, value: "Reading", detail: book.title)
    }

    private func tile(_ tile: Tile) -> some View {
        NavigationLink {
            TopicScreen(topic: tile.topic, span: tile.span, onOpenDay: onOpenDay)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(tile.topic.title, systemImage: tile.topic.symbol)
                    .font(.DS.sans(size: 13, weight: .medium))
                    .foregroundStyle(tile.topic.color)
                    .lineLimit(1)
                Text(tile.value)
                    .font(.DS.sans(size: 19, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(tile.detail)
                    .font(.DS.sans(size: 13))
                    .foregroundStyle(Color.DS.fg2)
                    .lineLimit(3)
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 92, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: Nothing yet, and Health

    @ViewBuilder
    private var nothingYet: some View {
        let store = ProgressStore.shared
        if store.hasLoaded {
            message("Nothing to look back on yet", "Log a workout, how you feel, a night's sleep or a book. How it changes over time shows up here.")
        } else if store.loadFailed {
            message("Couldn't load your notes", "Check your connection, then pull down to try again.")
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.DS.sans(size: 16, weight: .semibold)).foregroundStyle(Color.DS.ink)
            Text(text).font(.DS.small).foregroundStyle(Color.DS.fg2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var health: some View {
        let store = HealthStore.shared
        if store.connection == .needsRequest {
            ask("Add Apple Health", "Your steps, sleep and heart rate from an iPhone, Apple Watch, Oura or WHOOP show up here too.", "Connect")
        } else if store.connection == .connected, store.needsHeartRate {
            ask("Heart rate in workouts", "Workouts can show your heart rate too.", "Allow")
        }
    }

    private func ask(_ title: String, _ text: String, _ button: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "heart.fill").foregroundStyle(Color.DS.mood).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink)
                Text(text).font(.DS.small).foregroundStyle(Color.DS.fg2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(button) {
                Task {
                    await HealthStore.shared.connect()
                    await HealthStore.shared.loadYear(force: true)
                }
            }
            .font(.DS.sans(size: 15, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .accessibilityIdentifier("connectHealthButton")
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }
}

#Preview { ProgressScreen() }
