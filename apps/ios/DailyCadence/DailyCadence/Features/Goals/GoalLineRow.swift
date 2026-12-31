import SwiftUI

/// Which lines have been put away, so each one comes up once.
enum GoalLinesSeen {
    static let key = "goalLine.putAway"

    static func contains(_ line: GoalLine, in seen: String) -> Bool { seen.split(separator: ",").contains { $0 == line.id } }

    static func adding(_ line: GoalLine, to seen: String) -> String {
        contains(line, in: seen) ? seen : (seen.split(separator: ",").map(String.init) + [line.id]).suffix(12).joined(separator: ",")
    }
}

/// One small line about goals on Today, a few times a year. Tapping it opens
/// the bigger version.
struct GoalLineRow: View {
    let onOpen: (GoalLine) -> Void

    @AppStorage(GoalLinesSeen.key) private var seen = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var today: CalendarDay { CalendarDay(TimelineStore.shared.currentDay) }

    var body: some View {
        // A stack, so there's something for the task to belong to while
        // there's no line.
        VStack(spacing: 0) {
            if let line = Self.line(today: today), !GoalLinesSeen.contains(line, in: seen) {
                row(line).transition(.opacity)
            }
        }
        .task(id: Needs(day: today, hasLoaded: GoalStore.shared.hasLoaded)) { await load() }
    }

    private struct Needs: Equatable {
        let day: CalendarDay
        let hasLoaded: Bool
    }

    /// What the line needs that Today doesn't load by itself.
    private func load() async {
        await GoalWordsStore.shared.refresh()
        let store = GoalStore.shared
        guard GoalLine.isEarlyMarch(today), store.hasLoaded, Self.newYearGoal(today) != nil, let userId = AuthStore.shared.currentUserId else { return }
        for month in 1...2 {
            if let day = CalendarDay("\(today.year)-\(month)-01") { await store.loadMonth(containing: day.date()) }
        }
        await ProgressStore.shared.load(userId: userId)
    }

    private static func newYearGoal(_ today: CalendarDay) -> Goal? {
        guard let start = CalendarDay("\(today.year)-01-01") else { return nil }
        let counts = GoalStore.shared.counts(from: start)
        return GoalLine.newYearGoal(GoalStore.shared.goals, year: today.year) { counts[$0.id] ?? 0 }
    }

    static func line(today: CalendarDay) -> GoalLine? {
        let store = GoalStore.shared, words = GoalWordsStore.shared.words
        guard store.hasLoaded else { return nil }
        if store.goals.isEmpty { return GoalLine.start(on: today, region: Locale.current.region?.identifier, words: words) }
        guard GoalLine.isLateJanuary(today) || GoalLine.isEarlyMarch(today), let goal = newYearGoal(today) else { return nil }
        let days = store.days(goal.id)
        if GoalLine.isLateJanuary(today) {
            return GoalLine.january(goal, done: days.count { $0.year == today.year && $0.month == 1 && $0 <= today }, today: today, words: words)
        }
        guard ProgressStore.shared.hasLoaded else { return nil }
        let input = GoalSummary.Input(goal, today: today)
        return GoalLine.march(goal, GoalSummary.year(input), done: input.yearTotal, today: today)
    }

    private func row(_ line: GoalLine) -> some View {
        HStack(spacing: 0) {
            Button { onOpen(line) } label: {
                HStack(spacing: 10) {
                    Image(systemName: line.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(line.goal?.color.main ?? Color.DS.honey)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(line.text)
                        .font(.DS.sans(size: 14, weight: .medium))
                        .foregroundStyle(Color.DS.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("goalLine")
            Button("Hide", systemImage: "xmark") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { seen = GoalLinesSeen.adding(line, to: seen) }
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.DS.fg2)
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .padding(.leading, 12)
        .background(Color.DS.sageSoft.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}
