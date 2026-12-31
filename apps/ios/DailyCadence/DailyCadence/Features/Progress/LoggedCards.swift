import SwiftUI

/// Everything finished or added up over the years: books, runs and walks.
/// It's here because it was logged. A goal about it adds one line.
enum LoggedCard: Identifiable {
    case books([LookBack.Book], thisYear: Int, goals: [Goal])
    case moves(MoveSummary, goals: [Goal])

    var id: String {
        switch self {
        case .books: "books"
        case .moves(let summary, _): summary.source.rawValue
        }
    }

    var goals: [Goal] {
        switch self {
        case .books(_, _, let goals), .moves(_, let goals): goals
        }
    }

    /// The ones there's something for. Those with a goal come first.
    @MainActor
    static func all(goals: [Goal]) -> [LoggedCard] {
        let notes = ProgressStore.shared.notes, today = CalendarDay(TimelineStore.shared.currentDay)
        func about(_ source: GoalSource) -> [Goal] { goals.filter { $0.counts == [source] } }
        var cards: [LoggedCard] = []
        let end = today.adding(1).date(), books = LookBack.finished(notes, in: .distantPast..<end)
        if !books.isEmpty {
            let start = CalendarDay("\(today.year)-01-01")?.date() ?? end
            cards.append(.books(books, thisYear: LookBack.finished(notes, in: start..<end).count, goals: about(.book)))
        }
        for source in [GoalSource.run, .walk] {
            if let summary = moves(source) { cards.append(.moves(summary, goals: about(source))) }
        }
        return cards.filter { !$0.goals.isEmpty } + cards.filter(\.goals.isEmpty)
    }

    @MainActor
    static func moves(_ source: GoalSource) -> MoveSummary? {
        let store = GoalStore.shared
        // Paused goals too: the runs still happened.
        let goals = store.goals.filter { $0.counts == [source] }
        let months = goals.isEmpty ? [:] : store.monthly(from: CalendarDay(Date(timeIntervalSince1970: 0)))
        return MoveSummary.make(
            source, notes: ProgressStore.shared.notes,
            checked: goals.map { .init(days: store.days($0.id), months: months[$0.id] ?? [:]) },
            today: CalendarDay(TimelineStore.shared.currentDay)
        )
    }
}

struct LoggedCardView: View {
    let card: LoggedCard
    let onOpenDay: (Date) -> Void
    let onOpenGoal: (Goal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch card {
            case .books(let books, let thisYear, _):
                NavigationLink {
                    TopicScreen(topic: .books, onOpenDay: onOpenDay)
                } label: {
                    header("book", .dusk, GoalSummary.count(books.count, "book", "books"), thisYear > 0 ? "\(thisYear) this year" : "All the ones you finished")
                }
                BookShelf(books: books) { onOpenDay(Calendar.current.startOfDay(for: $0.day)) }
            case .moves(let summary, _):
                NavigationLink {
                    MovesScreen(source: summary.source, onOpenDay: onOpenDay)
                } label: {
                    VStack(alignment: .leading, spacing: 14) {
                        header(summary.source == .run ? "figure.run" : "figure.walk", summary.source.color, summary.title, summary.detail)
                        if !summary.weeks.isEmpty { GoalChartView(chart: .weeks(summary.weeks), color: summary.source.color) }
                    }
                    .contentShape(Rectangle())
                }
            }
            ForEach(card.goals) { goalLine($0) }
        }
        .buttonStyle(.plain)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    private func header(_ symbol: String, _ color: GoalColor, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            GoalIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.DS.sans(size: 17, weight: .semibold)).foregroundStyle(Color.DS.ink)
                Text(detail).font(.DS.small).foregroundStyle(Color.DS.fg2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.DS.fg2).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func goalLine(_ goal: Goal) -> some View {
        let today = CalendarDay(TimelineStore.shared.currentDay), done = GoalStore.shared.doneCount(goal.id, inWeekOf: today)
        return Button { onOpenGoal(goal) } label: {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(goal.color.soft, lineWidth: 4)
                        Circle().trim(from: 0, to: min(1, Double(done) / Double(max(1, goal.target))))
                            .stroke(goal.color.main, style: .init(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                    Text("Goal: \(done) of \(goal.target) \(goal.target == 1 ? goal.unit.one : goal.unit.many) this week")
                        .font(.DS.sans(size: 15, weight: .medium))
                        .foregroundStyle(Color.DS.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityHint("Opens the goal.")
    }
}

private extension GoalSource {
    var color: GoalColor { self == .walk ? .moss : .clay }
}

/// Every year of runs or walks, by month.
struct MovesScreen: View {
    let source: GoalSource
    let onOpenDay: (Date) -> Void

    private static let latestShown = 12

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let summary = LoggedCard.moves(source) {
                    ForEach(summary.years) { year($0) }
                    latest
                }
            }
            .padding(16)
            .readableWidth()
        }
        .background(Color.DS.bg1)
        .navigationTitle(source == .walk ? "Walks" : "Runs")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func year(_ year: MoveSummary.Year) -> some View {
        let hasDistance = year.meters > 0, usesMiles = Locale.current.measurementSystem == .us, times = MoveSummary.times(source, year.count)
        let values = hasDistance ? year.monthMeters.map { $0 / (usesMiles ? 1609.344 : 1000) } : year.monthCounts.map(Double.init)
        let most = max(values.max() ?? 0, 0.1)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(year.year)).font(.DS.sans(size: 17, weight: .semibold)).foregroundStyle(Color.DS.ink).accessibilityAddTraits(.isHeader)
                Text(hasDistance ? "\(GoalSummary.distance(year.meters, usesMiles: usesMiles)) · \(times)" : times).font(.DS.small).foregroundStyle(Color.DS.fg2)
            }
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<12, id: \.self) { month in
                    VStack(spacing: 4) {
                        Text(values[month] > 0 ? GoalSummary.amount(values[month]) : " ").font(.DS.sans(size: 11, weight: .semibold)).foregroundStyle(Color.DS.ink).lineLimit(1).minimumScaleFactor(0.7)
                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                            .fill(values[month] > 0 ? source.color.main : source.color.soft)
                            .frame(height: values[month] > 0 ? max(4, 80 * values[month] / most) : 2)
                        Text(Calendar.current.veryShortStandaloneMonthSymbols[month]).font(.DS.sans(size: 11)).foregroundStyle(Color.DS.fg2)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("\(Calendar.current.standaloneMonthSymbols[month]): \(GoalSummary.amount(values[month]))")
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    @ViewBuilder
    private var latest: some View {
        let moves = ProgressStore.shared.notes.filter { $0.distances?[source.rawValue] != nil && CalendarDay($0.occurredAt) <= CalendarDay(TimelineStore.shared.currentDay) }
            .sorted { $0.occurredAt > $1.occurredAt }.prefix(Self.latestShown)
        if !moves.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Latest").font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(moves.enumerated()), id: \.offset) { place, move in
                        if place > 0 { Divider() }
                        Button { onOpenDay(Calendar.current.startOfDay(for: move.occurredAt)) } label: {
                            HStack {
                                Text(move.occurredAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).foregroundStyle(Color.DS.ink)
                                Spacer(minLength: 8)
                                if let meters = move.distances?[source.rawValue], meters > 0 {
                                    Text(GoalSummary.distance(meters, usesMiles: Locale.current.measurementSystem == .us)).foregroundStyle(Color.DS.fg2)
                                }
                            }
                            .font(.DS.sans(size: 15))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the day.")
                    }
                }
                .padding(.horizontal, 14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            }
        }
    }
}
