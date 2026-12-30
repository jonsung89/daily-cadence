import SwiftUI

/// The goals a note counts toward, to turn on or off. Hidden without goals
/// and for something that hasn't happened yet.
struct NoteGoalsSection: View {
    let draft: NoteDraftStore
    let date: Date
    /// The note being edited, as it was.
    let original: MockNote?

    var body: some View {
        let day = CalendarDay(date)
        let goals = GoalStore.shared.goals.filter { !$0.isPaused || isLinked($0, on: day) }
        if !goals.isEmpty, date <= Date.now.addingTimeInterval(60) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Counts toward")
                    .font(.DS.caption)
                    .foregroundStyle(Color.DS.fg2)
                FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                    ForEach(goals) { chip($0, on: day) }
                }
            }
        }
    }

    private func chip(_ goal: Goal, on day: CalendarDay) -> some View {
        let isOn = isOn(goal, on: day), isTaken = isTaken(goal, on: day)
        return Button { draft.goals[goal.id] = !isOn } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn || isTaken ? "checkmark" : goal.symbol)
                    .foregroundStyle(goal.color.main)
                    .contentTransition(.symbolEffect(.replace))
                Text(isTaken ? "\(goal.name), already done" : goal.name)
                    .foregroundStyle(Color.DS.ink)
            }
            .font(.DS.sans(size: 13, weight: .medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(isOn ? goal.color.soft : Color.DS.bg2.opacity(0.8), in: .capsule)
            .overlay { if isOn { Capsule().strokeBorder(goal.color.main, lineWidth: 1) } }
            .opacity(isTaken ? 0.6 : 1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isTaken)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func isLinked(_ goal: Goal, on day: CalendarDay) -> Bool {
        guard let original else { return false }
        return GoalStore.shared.completion(goal.id, on: day)?.noteId == original.id
    }

    /// Another note that day counts already. A goal counts once a day.
    private func isTaken(_ goal: Goal, on day: CalendarDay) -> Bool {
        guard let noteId = GoalStore.shared.completion(goal.id, on: day)?.noteId else { return false }
        return noteId != original?.id
    }

    /// What `GoalStore.noteSaved` will do with the draft as it is.
    private func isOn(_ goal: Goal, on day: CalendarDay) -> Bool {
        guard !isTaken(goal, on: day) else { return false }
        if let choice = draft.goals[goal.id] { return choice }
        var note = MockNote(occurredAt: date, type: draft.selectedType, content: .text(title: draft.title))
        note.workoutActivity = draft.workoutActivity
        note.workoutEntries = draft.workoutEntries
        guard let original else {
            return goal.counts(note) && !goal.isPaused && day >= CalendarDay(goal.createdAt)
        }
        if goal.counts(original) != goal.counts(note) { return goal.counts(note) }
        return GoalStore.shared.goals(countedBy: original.id, on: CalendarDay(original.occurredAt ?? date)).contains(goal)
    }
}
