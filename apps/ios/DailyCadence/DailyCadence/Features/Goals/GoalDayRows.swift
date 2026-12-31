import SwiftUI

/// A day's goals under its notes in Calendar. Today and earlier they can be
/// checked off; later on only the ones set for that day show.
struct GoalDayRows: View {
    let day: Date

    var body: some View {
        let day = CalendarDay(day)
        let isFuture = day > CalendarDay(TimelineStore.shared.currentDay)
        let goals = GoalStore.shared.active(on: day).filter { !isFuture || $0.isSet(for: day) || $0.planned(on: day) != nil }
        if !goals.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(isFuture ? "Planned" : "Goals")
                    .font(.DS.sans(size: 13, weight: .semibold))
                    .foregroundStyle(Color.DS.fg2)
                    .padding(.top, 10)
                    .accessibilityAddTraits(.isHeader)
                ForEach(goals) { row($0, day: day, isFuture: isFuture) }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private func row(_ goal: Goal, day: CalendarDay, isFuture: Bool) -> some View {
        let isDone = GoalStore.shared.isDone(goal.id, on: day)
        let label = HStack(spacing: 10) {
            Image(systemName: isDone ? "checkmark.circle.fill" : goal.planned(on: day) != nil ? "flag.fill" : isFuture ? "circle.dashed" : "circle")
                .font(.system(size: 20))
                .foregroundStyle(goal.color.main)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 1) {
                Text(goal.name)
                    .font(.DS.sans(size: 15, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                if let planned = goal.planned(on: day) { Text(planned).font(.DS.small).foregroundStyle(Color.DS.fg2) }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        if isFuture {
            label.accessibilityElement(children: .combine)
        } else {
            GoalRingButton(goal: goal, day: day) { label }
                .sensoryFeedback(.success, trigger: isDone) { !$0 && $1 }
        }
    }
}

/// Goal marks in a month cell: a filled bar for one that was done, an
/// outlined one for a set day still to come. Bars, so they don't read as the
/// dots for notes.
struct GoalDayMarks: View {
    let day: Date

    var body: some View {
        let marks = Self.marks(for: CalendarDay(day), today: CalendarDay(TimelineStore.shared.currentDay))
        HStack(spacing: 2) {
            ForEach(marks.prefix(4), id: \.goal.id) { mark in
                if mark.isDone {
                    Capsule().fill(mark.goal.color.main).frame(width: 8, height: 4)
                } else {
                    Capsule().strokeBorder(mark.goal.color.main, lineWidth: 1).frame(width: 8, height: 4)
                }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    static func marks(for day: CalendarDay, today: CalendarDay) -> [(goal: Goal, isDone: Bool)] {
        GoalStore.shared.goals.compactMap { goal in
            if GoalStore.shared.isDone(goal.id, on: day) { return (goal, true) }
            return day >= today && !goal.isPaused && goal.hasStarted(by: day) && (goal.isSet(for: day) || goal.planned(on: day) != nil) ? (goal, false) : nil
        }
    }

    static func spoken(for day: Date) -> String? {
        let marks = marks(for: CalendarDay(day), today: CalendarDay(TimelineStore.shared.currentDay))
        let done = marks.filter(\.isDone).map(\.goal.name), planned = marks.filter { !$0.isDone }.map(\.goal.name)
        let parts = [done.isEmpty ? nil : "Goals done: \(done.joined(separator: ", "))",
                     planned.isEmpty ? nil : "Planned: \(planned.joined(separator: ", "))"].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }
}
