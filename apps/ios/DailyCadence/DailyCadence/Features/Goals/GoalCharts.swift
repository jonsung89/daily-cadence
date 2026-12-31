import SwiftUI

extension GoalSummary.Input {
    /// What's on the phone about a goal right now.
    @MainActor
    init(_ goal: Goal, today: CalendarDay) {
        let store = GoalStore.shared, progress = ProgressStore.shared
        self.init(goal: goal, days: store.days(goal.id).filter { $0 <= today }, notes: progress.notes, today: today, words: GoalWordsStore.shared.words)
        yearTotal = CalendarDay("\(today.year)-01-01").flatMap { store.counts(from: $0)[goal.id] } ?? 0
        if goal.counts == [.sleep] { nights = progress.days(.sleep, health: HealthStore.shared.year) }
        if goal.counts == [.strength], let id = GoalSummary.mostLogged(progress.notes), let samples = progress.history[id],
           let name = ExerciseStore.shared.exercises.first(where: { $0.id == id })?.name, let strength = LookBack.strength(samples, today: today.date().addingTimeInterval(24 * 3600 - 1)) {
            lift = (name, strength)
        }
        if GoalSummary.showsPhotos(goal) { photos = Self.photoNotes(goal, today: today).compactMap { progress.photos[$0] ?? nil } }
    }

    /// The notes whose photos the chart would show.
    @MainActor
    static func photoNotes(_ goal: Goal, today: CalendarDay) -> [UUID] {
        let store = GoalStore.shared
        return store.notes(countedBy: goal.id, in: GoalSummary.shownMonth(days: store.days(goal.id), today: today))
    }
}

/// The goals at the top of Progress, one card each.
struct GoalCharts: View {
    let goals: [Goal]
    let isWide: Bool
    let onOpen: (Goal) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Goals")
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            // Two stacks instead of a grid, so a short card doesn't leave a gap.
            let columns = isWide && goals.count > 1 && !typeSize.isAccessibilitySize ? 2 : 1
            HStack(alignment: .top, spacing: 14) {
                ForEach(0..<columns, id: \.self) { column in
                    VStack(spacing: 14) {
                        ForEach(goals.indices.filter { $0 % columns == column }, id: \.self) { GoalChartCard(goal: goals[$0], onOpen: onOpen) }
                    }
                }
            }
        }
    }
}

private struct GoalChartCard: View {
    let goal: Goal
    let onOpen: (Goal) -> Void

    private var today: CalendarDay { CalendarDay(TimelineStore.shared.currentDay) }

    var body: some View {
        let summary = GoalSummary.progress(.init(goal, today: today))
        Button { onOpen(goal) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    GoalIcon(symbol: goal.symbol, color: goal.color)
                    VStack(alignment: .leading, spacing: 1) {
                        if summary.title != goal.name {
                            Text(goal.name).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
                        }
                        Text(summary.title).font(.DS.sans(size: 17, weight: .semibold)).foregroundStyle(Color.DS.ink)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.DS.fg2)
                        .accessibilityHidden(true)
                }
                if let detail = summary.detail { Text(detail).font(.DS.small).foregroundStyle(Color.DS.fg2) }
                GoalChartView(chart: summary.chart, color: goal.color)
                if let fact = summary.fact {
                    Text(fact).font(.DS.small).foregroundStyle(Color.DS.ink).multilineTextAlignment(.leading)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the goal.")
        .task(id: Needs(goal: goal, load: ProgressStore.shared.historyAttempt, notes: photoNotes, lift: lift)) {
            if let lift { await ProgressStore.shared.loadHistory(of: lift) }
            await ProgressStore.shared.loadPhotos(of: photoNotes)
        }
    }

    private struct Needs: Equatable {
        let goal: Goal
        let load: Int
        let notes: [UUID]
        let lift: UUID?
    }

    private var photoNotes: [UUID] { GoalSummary.showsPhotos(goal) ? GoalSummary.Input.photoNotes(goal, today: today) : [] }
    private var lift: UUID? { goal.counts == [.strength] ? GoalSummary.mostLogged(ProgressStore.shared.notes) : nil }
}

/// The picture of a goal, without its title.
struct GoalChartView: View {
    let chart: GoalSummary.Chart
    let color: GoalColor

    var body: some View {
        Group {
            switch chart {
            case .month(let month, let done): MonthDots(month: month, done: done, color: color)
            case .weeks(let weeks): WeekBars(weeks: weeks, color: color)
            case .books(let books): BookShelf(books: books)
            case .nights(let before, let now): nights(before, now)
            case .strength(let strength): StrengthChart(strength: strength, color: color.main)
            case .photos(let photos): PhotoGrid(photos: photos)
            }
        }
        // Text in a chart has no room to grow. The title and the line under
        // it do.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func nights(_ before: Double, _ now: Double) -> some View {
        VStack(spacing: 8) {
            night("30 days before", before, max(before, now), color.main.opacity(0.45))
            night("Last 30 days", now, max(before, now), color.main)
        }
    }

    private func night(_ title: String, _ hours: Double, _ most: Double, _ fill: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).foregroundStyle(Color.DS.fg2)
                Spacer()
                Text(NoteDetails.length(Int((hours * 60).rounded()))).fontWeight(.semibold).foregroundStyle(Color.DS.ink)
            }
            .font(.DS.sans(size: 13))
            Capsule().fill(color.soft)
                .overlay(alignment: .leading) {
                    GeometryReader { box in Capsule().fill(fill).frame(width: box.size.width * hours / max(most, 0.1)) }
                }
                .frame(height: 12)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A month with a filled circle on each day it was done.
private struct MonthDots: View {
    let month: CalendarDay
    let done: Set<CalendarDay>
    let color: GoalColor

    var body: some View {
        let first = Goal.week(of: month)[0], end = month.adding(32).monthStart
        let days = (0..<42).map { first.adding($0) }.prefix(while: { $0 < end })
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 3) {
            ForEach(Array(MonthGridModel.weekdaySymbols(calendar: .current).enumerated()), id: \.offset) { _, symbol in
                Text(symbol).font(.DS.sans(size: 11, weight: .semibold)).foregroundStyle(Color.DS.fg2).frame(minHeight: 20)
            }
            ForEach(Array(days), id: \.self) { day in
                if day < month {
                    Color.clear.frame(height: 26)
                } else {
                    let isDone = done.contains(day)
                    Text("\(day.day)")
                        .font(.DS.sans(size: 12, weight: isDone ? .semibold : .regular))
                        .foregroundStyle(isDone ? Color.DS.fgOnAccent : Color.DS.ink)
                        .frame(width: 26, height: 26)
                        .background(isDone ? color.main : .clear, in: .circle)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A bar for each week with its number on top.
private struct WeekBars: View {
    let weeks: [GoalSummary.Week]
    let color: GoalColor

    private static let height: CGFloat = 84

    var body: some View {
        let most = max(weeks.map(\.value).max() ?? 0, 0.1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(weeks.enumerated()), id: \.element.id) { index, week in
                VStack(spacing: 4) {
                    Text(week.value > 0 ? GoalSummary.amount(week.value) : " ")
                        .font(.DS.sans(size: 12, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(week.value > 0 ? color.main : color.soft)
                        .frame(height: week.value > 0 ? max(4, Self.height * week.value / most) : 2)
                    Text(label(index) ?? " ")
                        .font(.DS.sans(size: 11))
                        .foregroundStyle(Color.DS.fg2)
                        .fixedSize()
                        .frame(width: 0, alignment: index == 0 ? .leading : .center)
                        .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .center)
                }
                .frame(maxWidth: 48)
                .accessibilityElement()
                .accessibilityLabel("Week of \(week.start.date().formatted(.dateTime.month(.wide).day())): \(GoalSummary.amount(week.value))")
            }
        }
    }

    /// The first week's day, then each month where it begins.
    private func label(_ index: Int) -> String? {
        let start = weeks[index].start
        if index == 0 { return start.date().formatted(.dateTime.month(.abbreviated).day()) }
        // The month the week ends in. Not right beside the first label.
        let month = start.adding(6).month
        guard index > 1, weeks[index - 1].start.adding(6).month != month else { return nil }
        return start.adding(6).date().formatted(.dateTime.month(.abbreviated))
    }
}

/// The user's own photos, newest first.
private struct PhotoGrid: View {
    let photos: [GoalSummary.Photo]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4), spacing: 8) {
            ForEach(photos.prefix(8)) { photo in
                VStack(spacing: 4) {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { ResolvedMediaPoster(payload: photo.media) }
                        .clipShape(.rect(cornerRadius: 10))
                    if !photo.title.isEmpty {
                        Text(photo.title).font(.DS.sans(size: 11)).foregroundStyle(Color.DS.fg2).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
