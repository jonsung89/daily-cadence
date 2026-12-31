import SwiftUI

/// A goal's week as a ring, with its icon in the middle. The icon turns into
/// a check on a day the goal is done.
struct GoalRing: View {
    let goal: Goal
    let day: CalendarDay
    var size: CGFloat = 52

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrations = 0

    private struct Shown: Equatable {
        let day: CalendarDay
        let isDone: Bool
    }

    var body: some View {
        let store = GoalStore.shared
        let isDone = store.isDone(goal.id, on: day)
        let progress = min(1, Double(store.doneCount(goal.id, inWeekOf: day)) / Double(max(1, goal.target)))
        ZStack {
            Circle().fill(goal.color.soft.opacity(isDone ? 1 : 0))
                .padding(size * 0.12)
            Circle().stroke(goal.color.soft, lineWidth: size * 0.1)
            Circle().trim(from: 0, to: progress)
                .stroke(goal.color.main, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: isDone ? "checkmark" : goal.symbol)
                .font(.system(size: size * 0.34, weight: isDone ? .bold : .medium))
                .foregroundStyle(goal.color.main)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .padding(size * 0.05)
        .frame(width: size, height: size)
        .background { if !reduceMotion { petals } }
        .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion ? 0 : celebrations) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            SpringKeyframe(0.86, duration: 0.12)
            SpringKeyframe(1.12, duration: 0.2)
            SpringKeyframe(1, duration: 0.3)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .spring(duration: 0.55, bounce: 0.25), value: progress)
        .animation(.easeOut(duration: 0.2), value: isDone)
        // Only when it's checked off, not when moving to a day it was done.
        .onChange(of: Shown(day: day, isDone: isDone)) { old, new in
            if old.day == new.day, new.isDone, !old.isDone { celebrations += 1 }
        }
        .sensoryFeedback(.success, trigger: celebrations)
        .accessibilityHidden(true)
    }

    /// Small petals that fly off the ring and fade.
    private var petals: some View {
        ForEach(0..<8, id: \.self) { index in
            Capsule()
                .fill(index.isMultiple(of: 2) ? goal.color.main : Color.DS.honey)
                .frame(width: size * 0.07, height: size * 0.15)
                .keyframeAnimator(initialValue: 0.0, trigger: celebrations) { content, time in
                    content
                        .opacity(time == 0 ? 0 : 1 - time)
                        .offset(y: -size * (0.46 + 0.34 * time))
                } keyframes: { _ in
                    LinearKeyframe(0.01, duration: 0.12)
                    CubicKeyframe(1, duration: 0.6)
                    MoveKeyframe(0)
                }
                .rotationEffect(.degrees(Double(index) * 45 + 22))
        }
    }
}

/// A ring that checks its goal off with a tap. A goal that's already done
/// opens a menu instead, so a second tap can't undo it by accident.
struct GoalRingButton<Label: View>: View {
    let goal: Goal
    let day: CalendarDay
    /// Leave out where a note can't be started.
    var onWrite: ((Goal) -> Void)?
    /// Leave out on the goal's own page.
    var onOpen: ((Goal) -> Void)?
    var onCheckOff: (Goal) -> Void = { _ in }
    @ViewBuilder let label: () -> Label

    var body: some View {
        let store = GoalStore.shared
        let completion = store.completion(goal.id, on: day)
        let canCheckOff = completion == nil && day <= CalendarDay(TimelineStore.shared.currentDay)
        Group {
            if canCheckOff {
                Menu(content: {
                    Button("Check it off", systemImage: "checkmark") { checkOff() }
                    more(writes: true)
                }, label: label, primaryAction: checkOff)
            } else {
                Menu {
                    if let completion {
                        Button("Not done after all", systemImage: "arrow.uturn.backward") {
                            store.uncheck(goal.id, on: day)
                        }
                        more(writes: completion.noteId == nil)
                    } else {
                        more(writes: false)
                    }
                } label: { label() }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(goal.name)
        .accessibilityValue(value(isDone: completion != nil))
        .accessibilityHint(canCheckOff ? "Checks it off." : "Shows what you can do.")
        .accessibilityActions {
            if canCheckOff, let onWrite { Button("Write about it") { onWrite(goal) } }
            if let onOpen { Button("See goal") { onOpen(goal) } }
        }
    }

    @ViewBuilder
    private func more(writes: Bool) -> some View {
        if writes, let onWrite {
            Button("Write about it", systemImage: "square.and.pencil") { onWrite(goal) }
        }
        if let onOpen { Button("See goal", systemImage: "chart.bar") { onOpen(goal) } }
    }

    private func checkOff() {
        GoalStore.shared.checkOff(goal.id, on: day)
        onCheckOff(goal)
    }

    private func value(isDone: Bool) -> String {
        let count = GoalStore.shared.doneCount(goal.id, inWeekOf: day)
        return "\(isDone ? "Done" : "Not done yet"), \(count) of \(goal.target) this week"
    }
}

/// The rings above the notes on Today.
struct GoalRingsRow: View {
    let day: CalendarDay
    let onWrite: (Goal) -> Void
    let onOpen: (Goal) -> Void
    let onCheckOff: (Goal) -> Void

    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 76

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(GoalStore.shared.active(on: day)) { goal in
                    GoalRingButton(goal: goal, day: day, onWrite: onWrite, onOpen: onOpen, onCheckOff: onCheckOff) {
                        VStack(spacing: 4) {
                            GoalRing(goal: goal, day: day)
                            Text(goal.name)
                                .font(.DS.sans(size: 12, weight: .semibold))
                                .foregroundStyle(Color.DS.ink)
                                .lineLimit(1)
                            Text("\(GoalStore.shared.doneCount(goal.id, inWeekOf: day)) of \(goal.target)")
                                .font(.DS.sans(size: 11))
                                .foregroundStyle(Color.DS.fg2)
                                .contentTransition(.numericText())
                        }
                        .frame(width: width)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Goals this week")
    }
}

/// The same goals as a list, for next to the day on a wide screen.
struct GoalRingsList: View {
    let day: CalendarDay
    let onWrite: (Goal) -> Void
    let onOpen: (Goal) -> Void
    let onCheckOff: (Goal) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(GoalStore.shared.active(on: day)) { goal in
                GoalRingButton(goal: goal, day: day, onWrite: onWrite, onOpen: onOpen, onCheckOff: onCheckOff) {
                    HStack(spacing: 12) {
                        GoalRing(goal: goal, day: day, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(goal.name)
                                .font(.DS.sans(size: 15, weight: .semibold))
                                .foregroundStyle(Color.DS.ink)
                                .multilineTextAlignment(.leading)
                            GoalWeekDots(goal: goal, day: day)
                        }
                        Spacer(minLength: 8)
                        Text("\(GoalStore.shared.doneCount(goal.id, inWeekOf: day)) of \(goal.target)")
                            .font(.DS.sans(size: 13))
                            .foregroundStyle(Color.DS.fg2)
                            .contentTransition(.numericText())
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Goals this week")
    }
}

/// Shows on a note which goals it counts toward.
struct GoalTags: View {
    let noteId: UUID?
    let occurredAt: Date?

    var body: some View {
        if let noteId, let occurredAt {
            let day = CalendarDay(occurredAt)
            let goals = GoalStore.shared.goals(countedBy: noteId, on: day)
            if !goals.isEmpty {
                FlowLayout(spacing: 6, rowSpacing: 4, alignment: .leading) {
                    ForEach(goals) { goal in
                        let count = GoalStore.shared.doneCount(goal.id, inWeekOf: day)
                        HStack(spacing: 5) {
                            Image(systemName: goal.symbol)
                                .foregroundStyle(goal.color.main)
                            Text("\(goal.name), \(count) of \(goal.target)")
                                .foregroundStyle(Color.DS.ink)
                        }
                        .font(.DS.sans(size: 12, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(goal.color.soft, in: .capsule)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Counts toward \(goal.name), \(count) of \(goal.target) that week")
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}
