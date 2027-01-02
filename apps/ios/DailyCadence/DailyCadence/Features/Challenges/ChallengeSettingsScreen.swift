import SwiftUI

struct ChallengeSettingsScreen: View {
    let challengeId: UUID
    var store = ChallengeStore.shared

    @Environment(\.challengeNavigator) private var navigator
    @State private var showsTasks = false
    @State private var confirmation: Removal?

    var body: some View {
        TimelineView(.everyMinute) { _ in
            if let challenge = store.challenge(challengeId) {
                settings(challenge)
            } else {
                ChallengeJoinPage(color: .pink) {
                    ChallengeJoinHeading(title: "Challenge unavailable")
                    Text("Go back to see your challenges.")
                }
            }
        }
        .navigationDestination(isPresented: $showsTasks) { taskSettings }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { action in
            Button("Cancel", role: .cancel) { confirmation = nil }
            Button(action.button, role: .destructive) { remove(action) }
        } message: { action in
            Text(action.message)
        }
    }

    private func settings(_ challenge: Challenge) -> some View {
        let color = challenge.color
        let today = store.today(for: challenge)
        let status = challenge.status(today: today)
        return ChallengeJoinPage(color: color) {
            ChallengeJoinHeading(title: challenge.name)
            ChallengeColorPicker(selection: setting(\.color, on: challenge))
            if !challenge.isPast(today: today) {
                ChallengeJoinCard(color: color) {
                    settingToggle("Cards on Timeline", symbol: "list.bullet", isOn: setting(\.showsOnTimeline, on: challenge), color: color)
                    ChallengeJoinDivider(color: color)
                    ChallengeReminderRow(minutes: setting(\.reminderMinutes, on: challenge), color: color)
                }
                ChallengeJoinCard(color: color) {
                    if status == .upcoming {
                        ChallengeFirstDayRow(day: setting(\.startsOn, on: challenge), today: today, color: color)
                        ChallengeJoinDivider(color: color)
                    }
                    Button { showsTasks = true } label: {
                        ChallengeJoinRow(title: "Tasks and amounts", symbol: "slider.horizontal.3", chevron: true, color: color)
                    }
                    .buttonStyle(.plain)
                    ChallengeJoinDivider(color: color)
                    ChallengeDayEndPicker(minutes: setting(\.dayEndsAt, on: challenge), color: color)
                    ChallengeJoinDivider(color: color)
                    ChallengeMissRulePicker(rule: setting(\.missRule, on: challenge), color: color)
                }
            }
            ChallengeJoinCard(color: color) {
                if status == .active || status == .upcoming {
                    removalButton(.leave, symbol: "xmark", color: color)
                } else {
                    removalButton(.delete, symbol: "trash", color: color)
                }
            }
        }
    }

    @ViewBuilder private var taskSettings: some View {
        if let challenge = store.challenge(challengeId), !challenge.isPast(today: store.today(for: challenge)) {
            ChallengeJoinPage(color: challenge.color) {
                ChallengeJoinHeading(title: "Tasks and amounts")
                ChallengeJoinCard(color: challenge.color) {
                    ChallengeTaskRows(tasks: setting(\.tasks, on: challenge), color: challenge.color)
                }
            }
        }
    }

    private func settingToggle(_ title: String, symbol: String, isOn: Binding<Bool>, color: ChallengeColor) -> some View {
        Toggle(isOn: isOn) {
            Label {
                Text(title).font(.DS.sans(size: 15, weight: .medium)).foregroundStyle(color.ink)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color.accent).frame(width: 20)
            }
        }
        .tint(color.accent)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
    }

    private func setting<Value: Equatable>(_ key: WritableKeyPath<Challenge, Value>, on original: Challenge) -> Binding<Value> {
        Binding(
            get: {
                (store.challenge(challengeId) ?? original)[keyPath: key]
            }, set: { value in
                Self.update(key, to: value, challengeId: challengeId, in: store)
            }
        )
    }

    /// Writes just the edited setting onto the latest copy from the store.
    static func update<Value: Equatable>(_ key: WritableKeyPath<Challenge, Value>, to value: Value, challengeId: UUID, in store: ChallengeStore) {
        guard var current = store.challenge(challengeId), current[keyPath: key] != value else { return }
        let today = store.today(for: current)
        guard key == \Challenge.color || !current.isPast(today: today) else { return }
        let previous = current
        current[keyPath: key] = value
        if key == \Challenge.startsOn {
            guard previous.status(today: today) == .upcoming,
                  (today...ChallengeJoinDraft.latestStart(from: today)).contains(current.startsOn) else { return }
        }
        if key == \Challenge.tasks {
            // A different type or unit must not inherit checks or reinterpret earlier amounts.
            for index in current.tasks.indices {
                let task = current.tasks[index]
                if let old = previous.tasks.first(where: { $0.id == task.id }),
                   old.kind != task.kind || old.unit != task.unit {
                    current.tasks[index].id = UUID()
                }
            }
        }
        store.save(current)
    }

    private func removalButton(_ action: Removal, symbol: String, color: ChallengeColor) -> some View {
        Button(role: .destructive) { confirmation = action } label: {
            ChallengeJoinRow(title: action.button, symbol: symbol, color: color)
        }
        .buttonStyle(.plain)
    }

    private func remove(_ action: Removal) {
        confirmation = nil
        guard let challenge = store.challenge(challengeId) else { return }
        let status = challenge.status(today: store.today(for: challenge))
        switch action {
        case .leave:
            guard status == .active || status == .upcoming else { return }
            store.leave(challengeId)
        case .delete:
            guard status == .left || status == .finished else { return }
            store.delete(challengeId)
        }
        navigator.replaceAll(.past)
    }

    private enum Removal {
        case leave, delete

        var title: String { self == .leave ? "Leave challenge" : "Delete challenge" }
        var button: String { self == .leave ? "Leave challenge" : "Delete" }
        var message: String {
            switch self {
            case .leave: "Your photos and days will stay in Your challenges."
            case .delete: "This permanently removes the challenge, its saved days, photos and vision board."
            }
        }
    }
}
