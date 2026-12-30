import SwiftUI

/// Looks back, with or without a goal. It only shows what's been logged, so
/// someone who never lifts doesn't see Strength.
struct ProgressScreen: View {
    /// Goes to the Timeline on that day.
    var onOpenDay: (Date) -> Void = { _ in }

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
            let tiles = tiles, hasStrength = !StrengthCard.exercises().isEmpty
            ScrollView {
                // Next to each other, everything fits without scrolling.
                let isSplit = isWide && hasStrength && !tiles.isEmpty && !typeSize.isAccessibilitySize
                let top = isSplit ? AnyLayout(HStackLayout(alignment: .top, spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                VStack(alignment: .leading, spacing: 14) {
                    top {
                        if hasStrength { StrengthCard(onOpenDay: onOpenDay) }
                        if !tiles.isEmpty {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : isWide && !isSplit ? 3 : 2), spacing: 12) {
                                ForEach(tiles) { tile($0) }
                            }
                        }
                    }
                    if tiles.isEmpty, !hasStrength { nothingYet }
                    health
                }
                .padding(16)
            }
            .tracksWide($isWide)
            .background(Color.DS.bg1)
            .navigationTitle("Progress")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileButton() } }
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
                let since = Calendar.current.date(byAdding: .day, value: -LookBack.window, to: today) ?? today
                let title = LookBack.moodTitle(days.filter { $0.key > since }.map(\.value)) ?? topic.text(comparison.now)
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

    private var books: Tile? {
        let notes = ProgressStore.shared.notes, calendar = Calendar.current, now = Date.now
        guard let start = calendar.dateInterval(of: .year, for: now)?.start, let lastStart = calendar.date(byAdding: .year, value: -1, to: start),
              let lastYear = calendar.date(byAdding: .year, value: -1, to: now) else { return nil }
        let finished = LookBack.finished(notes, in: start..<now.addingTimeInterval(1)).count, before = LookBack.finished(notes, in: lastStart..<lastYear).count
        if finished > 0 || before > 0 {
            return Tile(topic: .books, value: "\(finished) this year", detail: before > 0 ? "\(before) by this time last year" : "Finished so far")
        }
        let reading = LookBack.reading(notes, since: calendar.date(byAdding: .month, value: -3, to: now) ?? now)
        if let book = reading.first { return Tile(topic: .books, value: "Reading", detail: book.title) }
        // Finished later last year than it is now.
        let all = LookBack.finished(notes, in: lastStart..<start).count
        return all > 0 ? Tile(topic: .books, value: "0 this year", detail: "\(all) last year") : nil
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
