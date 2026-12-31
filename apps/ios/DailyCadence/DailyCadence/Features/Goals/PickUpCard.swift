import SwiftUI

/// After a quiet stretch: a few easy ways back in, and no counting of what
/// was missed.
struct PickUpCard: View {
    let goal: Goal
    let today: CalendarDay

    /// The last day done when this was put away, by goal.
    @AppStorage("goals.pickUp.dismissed") private var dismissed = ""

    var body: some View {
        if let since = GoalStore.shared.quietSince(goal, today: today), !dismissed.contains(key(since)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Pick up from here?")
                        .font(.DS.sans(size: 16, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Dismiss", systemImage: "xmark") { putAway(since) }
                        .labelStyle(.iconOnly)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.DS.fg2)
                        .buttonStyle(.plain)
                        .frame(width: 44, height: 44)
                }
                Text(small)
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    choice("checkmark.circle", "I did it today") { GoalStore.shared.checkOff(goal.id, on: today) }
                    if goal.weekdays.isEmpty, goal.timesPerWeek > 1 {
                        Divider()
                        choice("minus.circle", "Go down to \(goal.timesPerWeek - 1) a week") {
                            var lighter = goal
                            lighter.timesPerWeek -= 1
                            GoalStore.shared.save(lighter)
                            putAway(since)
                        }
                    }
                    Divider()
                    choice("moon", "Pause it for now") { GoalStore.shared.setPaused(true, goal.id) }
                }
                .padding(.top, 4)
            }
            .padding(.leading, 14)
            .padding(.vertical, 4)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            .transition(.opacity)
        }
    }

    /// The small version that counts too.
    private var small: String {
        if let badDay = goal.plan?.badDay { return "\(badDay)." }
        return GoalPreset.find(goal.preset)?.nudge ?? "Five minutes counts."
    }

    private func choice(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.25)) { action() } } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(goal.color.main).frame(width: 24).accessibilityHidden(true)
                Text(title).font(.DS.sans(size: 15, weight: .medium)).foregroundStyle(Color.DS.ink)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func key(_ since: CalendarDay) -> String { "\(goal.id.uuidString) \(since.string)" }

    private func putAway(_ since: CalendarDay) {
        // Only the latest for each goal is worth keeping.
        let others = dismissed.split(separator: ",").filter { !$0.hasPrefix(goal.id.uuidString) }.map(String.init)
        withAnimation(.snappy(duration: 0.25)) { dismissed = (others + [key(since)]).joined(separator: ",") }
    }
}
