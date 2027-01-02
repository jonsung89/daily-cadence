import SwiftUI

struct MissedChallengeDays: View {
    let challengeId: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirming = false
    @State private var opened = MissedTaskRows()
    @State private var listHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    private var store: ChallengeStore { .shared }

    var body: some View {
        ChallengePage(id: challengeId) { challenge, today in
            let missing = challenge.missingTasks(in: store, evenIfUpdating: true)
            let remaining = missing.days
            let rows = missing.keeping(opened, for: challenge, today: today)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(challenge.missedTitle(days: remaining, today: today, store: store))
                        .font(.DS.serif(size: 28, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    LazyVStack(spacing: 12) {
                        ForEach(rows.days, id: \.self) { day in
                            tasks(challenge, day: day, rows: rows)
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.top, 28)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                if typeSize.isAccessibilitySize { footer(challenge, days: remaining, today: today) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !typeSize.isAccessibilitySize { footer(challenge, days: remaining, today: today) }
            }
            .background(challenge.color.bottom.ignoresSafeArea())
            .onChange(of: rows, initial: true) { _, value in opened = value }
            .task(id: remaining.isEmpty) {
                guard remaining.isEmpty else { return }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                dismiss()
            }
        }
        // As tall as what's in it, so the tasks show on a small iPhone too.
        .presentationDetents(listHeight == 0 ? [.medium] : [.height(listHeight + footerHeight)])
    }

    private func tasks(_ challenge: Challenge, day: CalendarDay, rows: MissedTaskRows) -> some View {
        let record = store.day(challenge.id, on: day)
        return VStack(alignment: .leading, spacing: 0) {
            if rows.count > 1 {
                Text(day.date().formatted(.dateTime.month(.wide).day()))
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .padding(.top, 10)
            }
            ForEach(rows.tasks(on: day, for: challenge)) { task in
                let checked = record.isDone(task.id)
                Button {
                    guard let current = store.challenge(challenge.id) else { return }
                    let today = store.today(for: current)
                    guard current.canCheck(day, today: today), day < today, !current.keptGoing.contains(day) else { return }
                    store.setDone(!checked, task: task.id, challenge: challenge.id, on: day)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: task.kind.symbol).frame(width: 22)
                        Text(task.dayTitle).font(.DS.sans(size: 15, weight: .medium))
                            .foregroundStyle(challenge.color.ink)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.system(size: 25))
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(task.dayTitle), day \(challenge.number(of: day))")
                .accessibilityValue(checked ? "Done" : "Not done")
            }
        }
        .padding(.horizontal, 16)
        .background(challenge.color.card, in: .rect(cornerRadius: 20))
        .sensoryFeedback(.success, trigger: record.doneCount(of: challenge)) { $1 > $0 }
    }

    private func footer(_ challenge: Challenge, days: [CalendarDay], today: CalendarDay) -> some View {
        let restartFirst = challenge.missRule == .startOver
        let color = challenge.color
        return VStack(spacing: 12) {
            Text("Your photos and notes stay, whichever you pick.")
                .font(.DS.sans(size: 15)).foregroundStyle(color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if restartFirst { restart(color.onAccent).tint(color.accent) }
            Button {
                store.markAllDone(challenge: challenge.id, on: days)
            } label: {
                Text("I did them").foregroundStyle(restartFirst ? color.ink : color.onAccent)
                    .frame(maxWidth: .infinity)
            }
            .tint(restartFirst ? color.card : color.accent)
            Button {
                store.keepGoing(challenge.id)
                dismiss()
            } label: {
                Text("Keep going from day \(challenge.number(of: today))")
                    .foregroundStyle(color.ink).frame(maxWidth: .infinity)
            }
            if !restartFirst { restart(color.ink) }
        }
        .buttonStyle(.glassProminent)
        .tint(color.card)
        .font(.DS.sans(size: 17, weight: .semibold))
        .controlSize(.large)
        .disabled(days.isEmpty)
        .padding(.horizontal, 22).padding(.vertical, 16)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        .background(color.bottom)
        .alert("Start again at day 1?", isPresented: $confirming) {
            Button("Start again", role: .destructive) {
                guard let current = store.challenge(challenge.id), store.missedDay(current, evenIfUpdating: true) != nil else { return }
                store.startOver(challenge.id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Today will be day 1. Your photos and notes stay.")
        }
    }

    private func restart(_ foreground: Color) -> some View {
        Button { confirming = true } label: {
            Text("Start again at day 1").foregroundStyle(foreground).frame(maxWidth: .infinity)
        }
    }
}

/// Remember which rows were shown, but always read their checks from the store.
struct MissedTaskRows: Equatable {
    private var ids: [CalendarDay: Set<UUID>] = [:]
    var days: [CalendarDay] { ids.keys.sorted() }
    var count: Int { ids.count }

    func tasks(on day: CalendarDay, for challenge: Challenge) -> [ChallengeTask] {
        challenge.tasks(on: day).filter { ids[day]?.contains($0.id) == true }
    }

    mutating func include(_ tasks: [ChallengeTask], on day: CalendarDay) {
        if !tasks.isEmpty { ids[day, default: []].formUnion(tasks.map(\.id)) }
    }

    func keeping(_ opened: Self, for challenge: Challenge, today: CalendarDay) -> Self {
        var rows = self
        guard challenge.status(today: today) == .active else { return rows }
        for day in opened.ids.keys where day < today && challenge.contains(day) && !challenge.keptGoing.contains(day) {
            rows.include(opened.tasks(on: day, for: challenge), on: day)
        }
        return rows
    }
}
