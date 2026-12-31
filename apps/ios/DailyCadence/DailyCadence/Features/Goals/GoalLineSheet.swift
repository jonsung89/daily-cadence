import SwiftUI

/// The bigger version of the line on Today: a few ideas for someone without a
/// goal, or how theirs is going.
struct GoalLineSheet: View {
    let line: GoalLine
    let onOpenGoal: (Goal) -> Void
    let onAdded: (Goal) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(GoalLinesSeen.key) private var seen = ""
    @State private var height: CGFloat = 420
    @State private var detent = PresentationDetent.height(420)
    /// The goal on its form: a new one, or the user's own to pick other days.
    @State private var onForm: Goal?
    @State private var isChanging = false
    @State private var daysAWeek = 1
    @State private var isGrown = false

    private var today: CalendarDay { CalendarDay(TimelineStore.shared.currentDay) }
    /// As it is now, not as it was when the line was tapped.
    private var goal: Goal? { line.goal.map { GoalStore.shared.goal($0.id) ?? $0 } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let goal {
                        if isChanging { change(goal) } else { look(goal) }
                    } else {
                        ideas
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 30)
                .padding(.bottom, 16)
                .readableWidth()
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { fit($0) }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.DS.bg1)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(item: $onForm) { picked in
                GoalForm(goal: picked, isNew: line.goal == nil) {
                    dismiss()
                    if line.goal == nil { onAdded(GoalStore.shared.goal(picked.id) ?? picked) } else { putAway() }
                }
            }
        }
        .presentationDetents([.height(height), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .onChange(of: onForm) { _, goal in detent = goal == nil && !isGrown ? .height(height) : .large }
        .onDisappear {
            // Once is enough for good news. A question waits for an answer.
            if case .start = line.kind { return }
            if case .january(_, isQuiet: true) = line.kind { return }
            putAway()
        }
    }

    /// As tall as what's in it.
    private func fit(_ content: CGFloat) {
        let isFitted = detent == .height(height)
        height = content.rounded(.up)
        if isFitted { detent = .height(height) }
    }

    private func putAway() { seen = GoalLinesSeen.adding(line, to: seen) }

    // MARK: - No goal yet

    @ViewBuilder
    private var ideas: some View {
        VStack(alignment: .leading, spacing: 4) {
            title(line.text)
            Text(GoalWordsStore.shared.words.line("start")).font(.DS.body).foregroundStyle(Color.DS.fg2)
        }
        GoalIdeas(isShort: true, onShowAll: { (isGrown, detent) = (true, .large) }) { onForm = $0 }
    }

    // MARK: - How it's going

    @ViewBuilder
    private func look(_ goal: Goal) -> some View {
        let summary = summary(goal), isQuiet = line.kind == .january(line.goal ?? goal, isQuiet: true)
        VStack(alignment: .leading, spacing: 4) {
            title(summary?.title ?? line.text)
            if let detail = summary?.detail { Text(detail).font(.DS.body).foregroundStyle(Color.DS.fg2) }
        }
        if let summary {
            GoalChartView(chart: summary.chart, color: goal.color)
                .padding(14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
        if isQuiet {
            quiet(goal)
        } else {
            if let fact = summary?.fact { text(line.kind == .year(line.goal ?? goal) ? fact : "\(fact) \(GoalWordsStore.shared.words.line("praise"))") }
            main("See goal") {
                dismiss()
                onOpenGoal(goal)
            }
        }
    }

    /// Nothing to draw for a month without a day in it.
    private func summary(_ goal: Goal) -> GoalSummary? {
        let input = GoalSummary.Input(goal, today: today)
        guard case .january = line.kind, let january = CalendarDay("\(today.year)-01-01") else { return GoalSummary.year(input) }
        return input.days.contains { $0.monthStart == january } ? GoalSummary.month(input, of: january) : nil
    }

    @ViewBuilder
    private func quiet(_ goal: Goal) -> some View {
        let words = GoalWordsStore.shared.words
        if goal.target > 1 {
            text(words.line("tooMany", ["days": GoalSummary.count(goal.target, "day", "days")]))
            main("Change days a week") {
                // Set days are picked by name, which is what the form is for.
                if !goal.weekdays.isEmpty { return onForm = goal }
                daysAWeek = goal.timesPerWeek
                withAnimation(.snappy(duration: 0.25)) { isChanging = true }
            }
            second("Keep it at \(goal.target)") { finish() }
        } else {
            text(words.line("rest"))
            main("Keep it going") { finish() }
            second("Pause goal") { finish { GoalStore.shared.setPaused(true, goal.id) } }
        }
    }

    private func change(_ goal: Goal) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            title("Days a week")
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { count in
                    GoalDayCircle(title: "\(count)", label: count == 1 ? "1 day a week" : "\(count) days a week",
                                  color: goal.color, isOn: daysAWeek == count) { daysAWeek = count }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(10)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            main("Save") {
                finish {
                    var changed = goal
                    changed.timesPerWeek = daysAWeek
                    if changed != goal { GoalStore.shared.save(changed) }
                }
            }
            HStack {
                second("Pause goal") { finish { GoalStore.shared.setPaused(true, goal.id) } }
                second("Cancel") { withAnimation(.snappy(duration: 0.25)) { isChanging = false } }
            }
        }
    }

    private func finish(_ action: () -> Void = {}) {
        action()
        putAway()
        dismiss()
    }

    // MARK: - Pieces

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.DS.sans(size: 20, weight: .semibold))
            .foregroundStyle(Color.DS.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func text(_ text: String) -> some View {
        Text(text).font(.DS.body).foregroundStyle(Color.DS.ink).fixedSize(horizontal: false, vertical: true)
    }

    private func main(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.fgOnAccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.DS.sage, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private func second(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.DS.sans(size: 15, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }
}
