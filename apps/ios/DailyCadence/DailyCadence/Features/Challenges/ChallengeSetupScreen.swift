import SwiftUI

struct ChallengeSetupScreen: View {
    @State var challenge: Challenge
    let isNew: Bool
    var store = ChallengeStore.shared

    @Environment(\.challengeNavigator) private var navigator
    @Environment(\.dynamicTypeSize) private var type
    @State private var pickedStart: CalendarDay?
    @State private var lengthEntry: String?
    @State private var editsBoard = false
    @State private var didSave = false
    @State private var saveIssue: String?

    private var color: ChallengeColor { challenge.color }
    private var lengthText: String { lengthEntry ?? String(challenge.length) }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let today = challenge.day(at: context.date)
            let first = firstDay(today: today)
            ChallengeJoinPage(color: color) {
                ChallengeJoinHeading(title: isNew ? "Make it yours" : challenge.name)
                if challenge.preset == nil { customFields }
                ChallengeJoinCard(color: color) {
                    ChallengeTaskRows(tasks: $challenge.tasks, color: color, allowsEmpty: true)
                    ChallengeJoinDivider(color: color)
                    ChallengeMissRulePicker(rule: $challenge.missRule, color: color)
                }
                if challenge.tasks.isEmpty {
                    Text("Add at least one task to start.")
                        .font(.DS.sans(size: 14))
                        .foregroundStyle(color.secondary)
                }
                ChallengeColorPicker(selection: $challenge.color)
                schedule(first: first, today: today)
                boardRow(facts: boardFacts(first: first))
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                ChallengeJoinAction(
                    title: isNew ? ChallengeJoinDraft.startTitle(for: first, today: today) : "Save changes",
                    color: color
                ) { save() }
                .disabled(didSave)
            }
        }
        .fullScreenCover(isPresented: $editsBoard) {
            VisionBoardEditor(challengeId: challenge.id, facts: boardFacts(first: firstDay(today: challenge.day(at: .now)))) {
                editsBoard = false
            }
        }
        .onDisappear {
            if isNew && !editsBoard && !didSave { VisionBoardStore.shared.discardDraft(for: challenge.id) }
        }
        .alert(isNew ? "Can't start challenge" : "Can't save changes", isPresented: Binding(
            get: { saveIssue != nil }, set: { if !$0 { saveIssue = nil } }
        )) {
            Button("OK", role: .cancel) { saveIssue = nil }
        } message: {
            Text(saveIssue ?? "")
        }
    }

    private var customFields: some View {
        ChallengeJoinCard(color: color) {
            TextField("Challenge name", text: $challenge.name)
                .frame(minHeight: 44)
                .onChange(of: challenge.name) { _, text in
                    if text.count > Challenge.maxNameLength { challenge.name = String(text.prefix(Challenge.maxNameLength)) }
                }
            ChallengeJoinDivider(color: color)
            VStack(alignment: .leading, spacing: 0) {
                Text("Length in days")
                    .foregroundStyle(color.secondary)
                    .accessibilityHidden(true)
                TextField("Length in days", text: Binding(get: { lengthText }, set: { lengthEntry = $0 }))
                    .keyboardType(.numberPad)
                    .frame(minHeight: 44)
                    .accessibilityHint("Enter 1 to 365 days.")
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func schedule(first: CalendarDay, today: CalendarDay) -> some View {
        ChallengeJoinCard(color: color) {
            if isNew || challenge.startsOn > today {
                ChallengeFirstDayRow(
                    day: Binding(get: { first }, set: { pickedStart = isNew && $0 == today ? nil : $0 }),
                    today: today, color: color
                )
            } else {
                ChallengeJoinRow(title: "First day", symbol: "calendar", value: first.date().formatted(.dateTime.month(.wide).day()), color: color)
            }
            ChallengeJoinDivider(color: color)
            if let length = ChallengeJoinDraft.length(lengthText) {
                ChallengeJoinRow(
                    title: length == 1 ? "Last day" : "Day \(length)", symbol: "target",
                    value: first.adding(length - 1).date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), color: color
                )
            } else {
                ChallengeJoinRow(title: "Last day", symbol: "target", value: "Enter 1 to 365 days", color: color)
            }
            ChallengeJoinDivider(color: color)
            ChallengeReminderRow(minutes: $challenge.reminderMinutes, color: color)
            ChallengeJoinDivider(color: color)
            ChallengeDayEndPicker(minutes: $challenge.dayEndsAt, color: color)
        }
    }

    private func boardRow(facts: VisionBoardFacts) -> some View {
        let board = VisionBoardStore.shared.board(for: challenge.id)
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return Button {
            if isNew { VisionBoardStore.shared.beginDraft(for: challenge.id) }
            editsBoard = true
        } label: {
            HStack {
                layout {
                    VisionBoardPicture(board: board, facts: facts, top: 190)
                        .frame(width: 58, height: 76)
                        .clipShape(.rect(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(board == nil ? "Make a vision board" : "Edit vision board")
                            .font(.DS.sans(size: 15, weight: .semibold))
                            .foregroundStyle(color.ink)
                        if board == nil {
                            Text("Optional").font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ChallengeJoinChevron(color: color)
            }
            .padding(12)
            .background(color.card, in: .rect(cornerRadius: 20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private func boardFacts(first: CalendarDay) -> VisionBoardFacts {
        var preview = challenge
        preview.startsOn = first
        preview.length = ChallengeJoinDraft.length(lengthText) ?? max(1, challenge.length)
        preview.name = ChallengeJoinDraft.trimmed(challenge.name, limit: Challenge.maxNameLength)
        if preview.name.isEmpty { preview.name = "Your challenge" }
        return preview.boardFacts
    }

    private func firstDay(today: CalendarDay) -> CalendarDay {
        ChallengeJoinDraft.firstDay(for: challenge, isNew: isNew, pickedStart: pickedStart, today: today)
    }

    private func save() {
        guard !didSave else { return }
        do {
            try ChallengeJoinDraft.save(
                challenge, length: lengthText, isNew: isNew, pickedStart: pickedStart, now: .now, store: store, navigator: navigator
            ) {
                Task { await ChallengeReminderScheduler.shared.requestPermissionAndRefresh() }
            }
            if isNew { VisionBoardStore.shared.publishDraft(for: challenge.id) }
            didSave = true
        } catch {
            saveIssue = error.localizedDescription
        }
    }
}
