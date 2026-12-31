import SwiftUI

/// A few questions, all of them optional, then a plan.
struct PlanQuestionsScreen: View {
    /// Hands back the goal with its plan, and the name, days and reminder
    /// that came with it.
    let onDone: (Goal) -> Void

    @State private var goal: Goal
    private let originalName: String
    @State private var answers: GoalPlan.Answers
    @State private var options: PlanWriter.Options?
    @State private var isLoading = false
    @State private var isWriting = false
    @State private var written: PlanWriter.Written?
    @State private var showsPlan = false
    @State private var usesDate: Bool
    @State private var date: Date

    private static let writer = DevFlags.planWriter ?? .shared

    init(goal: Goal, onDone: @escaping (Goal) -> Void) {
        self.onDone = onDone
        originalName = goal.name
        _goal = State(initialValue: goal)
        var answers = goal.plan?.answers ?? .init()
        // A date that has passed is nothing to plan for any more.
        let start = max(.today, goal.startsOn ?? .today)
        if let until = answers.until, until <= start { answers.until = nil }
        _answers = State(initialValue: answers)
        _usesDate = State(initialValue: answers.until != nil)
        _date = State(initialValue: answers.until?.date() ?? Calendar.current.date(byAdding: .month, value: 3, to: start.date()) ?? .now)
    }

    /// The plan begins today, or with the goal when that's later.
    private var start: CalendarDay { max(.today, goal.startsOn ?? .today) }
    private var questions: PlanQuestions? { PlanQuestions.find(goal.preset) }
    private var isRace: Bool { PlanMaker.isRace(preset: goal.preset, name: "\(answers.aim ?? "") \(goal.name)") }

    var body: some View {
        ScrollView {
            if let questions {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Answer what you like. Leave the rest.")
                        .font(.DS.small)
                        .foregroundStyle(Color.DS.fg2)
                    if let title = questions.aimTitle(from: start) {
                        PlanChoice(title: title, options: questions.aims.map(\.label), answer: $answers.aim, prompt: "What do you have in mind?")
                    }
                    dateQuestion
                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Getting a few questions ready").font(.DS.small).foregroundStyle(Color.DS.fg2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .accessibilityElement(children: .combine)
                    } else {
                        PlanChoice(title: questions.levelTitle, options: options?.levels ?? questions.levels, answer: $answers.level, prompt: "Where are you now?")
                        PlanChoice(title: options == nil ? questions.moreTitle : "What gets in the way?", options: options?.obstacles ?? questions.more.map(\.label), answer: $answers.more, prompt: "Say it your way")
                        reasons(options?.reasons ?? questions.reasons)
                    }
                }
                .padding(16)
                .padding(.bottom, 12)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.DS.bg1)
        .navigationTitle("Make a plan")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: make) {
                ZStack {
                    Text("Make my plan").opacity(isWriting ? 0 : 1)
                    if isWriting { ProgressView().tint(Color.DS.fgOnAccent) }
                }
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.fgOnAccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.DS.sage, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .disabled(isWriting || isLoading)
            .accessibilityLabel(isWriting ? "Making your plan" : "Make my plan")
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .navigationDestination(isPresented: $showsPlan) {
            PlanPreview(goal: named(goal), answers: $answers, written: written) { onDone($0) }
        }
        .task { await prepare() }
        .onChange(of: usesDate) { answers.until = usesDate ? CalendarDay(date) : nil }
        .onChange(of: date) { if usesDate { answers.until = CalendarDay(date) } }
    }

    // MARK: Questions

    private var dateTitle: String {
        let name = "\(answers.aim ?? "") \(goal.name)".lowercased()
        if isRace { return "When's the race?" }
        if name.contains("trip") { return "When's the trip?" }
        if name.contains("hike") { return "When's the hike?" }
        return "Working toward a date?"
    }

    private var dateQuestion: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlanTitle(dateTitle)
            HStack(spacing: 8) {
                PlanChip(isRace ? "No race yet" : "No date", isOn: !usesDate) { withAnimation(.snappy(duration: 0.2)) { usesDate = false } }
                PlanChip("Pick a date", isOn: usesDate) { withAnimation(.snappy(duration: 0.2)) { usesDate = true } }
            }
            if usesDate {
                DatePicker("Date", selection: $date, in: start.adding(1).date()..., displayedComponents: .date)
                    .font(.DS.body)
                    .padding(12)
                    .background(Color.DS.bg2, in: .rect(cornerRadius: 12))
            }
        }
    }

    private func reasons(_ options: [String]) -> some View {
        let own = answers.reasons.filter { !options.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                PlanTitle("What are you hoping for?")
                Text("Pick any").font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
            }
            FlowLayout(spacing: 8, rowSpacing: 8, alignment: .leading) {
                ForEach(options + own, id: \.self) { reason in
                    PlanChip(reason, isOn: answers.reasons.contains(reason)) {
                        if let index = answers.reasons.firstIndex(of: reason) { answers.reasons.remove(at: index) } else { answers.reasons.append(reason) }
                    }
                }
            }
            OwnAnswerField(prompt: "Or say it your way") { answers.reasons.append($0) }
        }
    }

    // MARK: Making it

    /// Fits the answers to a goal in the user's own words.
    private func prepare() async {
        guard goal.preset == nil, options == nil, !isLoading, Self.writer.isReady() else { return }
        isLoading = true
        options = await Self.writer.options(for: goal.name)
        isLoading = false
    }

    private func make() {
        // The outlines cover every answer to pick from. Their own words get
        // steps written for them.
        let questions = questions
        let isOwn = goal.preset == nil
            || (answers.aim.map { aim in questions?.aims.contains { $0.label == aim } == false } ?? false)
            || (answers.more.map { more in questions?.more.contains { $0.label == more } == false } ?? false)
        guard isOwn, Self.writer.isReady() else {
            written = nil
            showsPlan = true
            return
        }
        isWriting = true
        Task {
            written = await Self.writer.steps(goal: goal.name, days: goal.target, answers: answers)
            isWriting = false
            showsPlan = true
        }
    }

    /// "Run" becomes "Run a 5K", unless they named it themselves.
    private func named(_ goal: Goal) -> Goal {
        var goal = goal
        guard let questions else { return goal }
        let preset = GoalPreset.find(goal.preset), isOurs = originalName == preset?.name || questions.aims.contains { $0.name == originalName }
        if isOurs, let aim = questions.aims.first(where: { $0.label == answers.aim }) { goal.name = aim.name }
        if let minutes = questions.more.first(where: { $0.label == answers.more })?.minutes, goal.reminderMinutes != nil { goal.reminderMinutes = minutes }
        return goal
    }
}

/// The plan before it's kept. Days, date and pace can still change.
private struct PlanPreview: View {
    @State var goal: Goal
    @Binding var answers: GoalPlan.Answers
    let written: PlanWriter.Written?
    let onDone: (Goal) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // A changed plan starts today too: the answers are about now. Only a
        // goal that's still waiting has its plan begin later.
        let result = PlanMaker(preset: goal.preset, name: goal.name, days: goal.target, answers: answers, start: max(.today, goal.startsOn ?? .today), written: written).make()
        ScrollView {
            if let result {
                VStack(alignment: .leading, spacing: 14) {
                    header(result.plan)
                    if let note = result.note { self.note(note, result.fixes) }
                    PlanDetails(plan: result.plan, color: goal.color)
                }
                .padding(16)
                .animation(.snappy(duration: 0.25), value: result)
            }
        }
        .background(Color.DS.bg1)
        .navigationTitle("Your plan")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button {
                    var planned = goal
                    planned.plan = result?.plan
                    onDone(planned)
                } label: {
                    Text("Looks good")
                        .font(.DS.sans(size: 16, weight: .semibold))
                        .foregroundStyle(Color.DS.fgOnAccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.DS.sage, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                Button(answers.until != nil ? "Change the date" : answers.isGentler ? "Back to the first plan" : "Make it gentler") {
                    if answers.until != nil { dismiss() } else { answers.isGentler.toggle() }
                }
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .background(.bar)
        }
    }

    private func header(_ plan: GoalPlan) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            GoalIcon(symbol: goal.symbol, color: goal.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.name).font(.DS.sans(size: 17, weight: .semibold)).foregroundStyle(Color.DS.ink)
                Text(goal.schedule()).font(.DS.small).foregroundStyle(Color.DS.fg2).contentTransition(.numericText())
                Text(ends(plan)).font(.DS.small).foregroundStyle(Color.DS.fg2)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if goal.weekdays.isEmpty {
                Stepper("Days a week", value: $goal.timesPerWeek, in: 1...7).labelsHidden()
                    .accessibilityValue(goal.schedule())
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    private func ends(_ plan: GoalPlan) -> String {
        let weeks = plan.weeks == 1 ? "1 week" : "\(plan.weeks) weeks", day = plan.end.date().formatted(PlanDetails.day(plan.end))
        if plan.answers.until != nil { return "\(weeks), \(PlanMaker.isRace(preset: goal.preset, name: goal.name) ? "race on" : "ready by") \(day)" }
        return "\(weeks), done by \(day)"
    }

    private func note(_ text: String, _ fixes: [PlanMaker.Fix]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(goal.color.main).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.DS.sans(size: 14)).foregroundStyle(Color.DS.ink).fixedSize(horizontal: false, vertical: true)
                ForEach(fixes, id: \.self) { fix in
                    Button(title(fix)) { apply(fix) }
                        .font(.DS.sans(size: 14, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .buttonStyle(.plain)
                        .frame(minHeight: 40)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(goal.color.soft.opacity(0.6), in: .rect(cornerRadius: 14))
    }

    private func title(_ fix: PlanMaker.Fix) -> String {
        switch fix {
        case .aim(let label): "Do \(label.prefix(1).lowercased() + label.dropFirst()) instead"
        case .date(let day): "Plan for \(day.date().formatted(PlanDetails.day(day)))"
        }
    }

    private func apply(_ fix: PlanMaker.Fix) {
        switch fix {
        case .aim(let label):
            answers.aim = label
            if let aim = PlanQuestions.find(goal.preset)?.aims.first(where: { $0.label == label }) { goal.name = aim.name }
        case .date(let day): answers.until = day
        }
    }
}

/// The steps and what goes with them.
struct PlanDetails: View {
    let plan: GoalPlan
    let color: GoalColor
    /// The week it's now, to point it out.
    var week: Int?

    static func day(_ day: CalendarDay) -> Date.FormatStyle {
        // The year only when leaving it out could be misread.
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return day < CalendarDay.today.adding(300) ? style : style.year()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                title("How you get there").padding(.bottom, 10)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    let isNow = week.map { (row.from...row.to).contains($0) } ?? false, isDone = week.map { $0 > row.to } ?? false
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Image(systemName: isDone ? "checkmark.circle.fill" : isNow ? "circle.inset.filled" : "circle")
                                .font(.system(size: 15))
                                .foregroundStyle(color.main)
                            if index < rows.count - 1 { Rectangle().fill(color.soft).frame(width: 2).frame(maxHeight: .infinity) }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GoalPlan.weeks(row.from, row.to)).font(.DS.sans(size: 13, weight: .semibold)).foregroundStyle(Color.DS.fg2)
                            Text(row.text).font(.DS.sans(size: 15)).foregroundStyle(Color.DS.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.bottom, index < rows.count - 1 ? 14 : 0)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(isDone ? "Done" : isNow ? "Now" : "")
                }
            }
            .padding(14)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 14) {
                line("shoeprints.fill", "Your first week", plan.firstWeek)
                if let tip = plan.tip { line("lightbulb", plan.answers.more ?? "Worth a try", tip) }
                line("cloud.rain", "On a bad day", plan.badDay)
                line("flag", "First milestone, week \(plan.milestoneWeek)", plan.milestone)
                if !plan.answers.reasons.isEmpty { line("heart", "Why you're doing it", plan.answers.reasons.joined(separator: ", ")) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
    }

    private var rows: [(from: Int, to: Int, text: String)] {
        var from = 1
        return plan.steps.map { step in
            defer { from += step.weeks }
            return (from, from + step.weeks - 1, step.text)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.DS.sans(size: 16, weight: .semibold)).foregroundStyle(Color.DS.ink).accessibilityAddTraits(.isHeader)
    }

    private func line(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color.main).frame(width: 22).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.DS.sans(size: 13, weight: .semibold)).foregroundStyle(Color.DS.fg2)
                Text(text).font(.DS.sans(size: 15)).foregroundStyle(Color.DS.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The whole plan, from a goal's page.
struct PlanScreen: View {
    let goalId: UUID
    @State private var isChanging = false
    @State private var isRemoving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            if let goal = GoalStore.shared.goal(goalId), let plan = goal.plan {
                let today = CalendarDay(TimelineStore.shared.currentDay), week = plan.week(on: today), start = goal.startNote(today: today)
                VStack(alignment: .leading, spacing: 14) {
                    Text(start ?? (week > plan.weeks ? "You made it through all \(plan.weeks) weeks." : "Week \(week) of \(plan.weeks)"))
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                    PlanDetails(plan: plan, color: goal.color, week: start == nil ? week : nil)
                    Button("Change the plan") { isChanging = true }
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(16)
                .readableWidth()
            }
        }
        .background(Color.DS.bg1)
        .navigationTitle("Your plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Remove plan", systemImage: "trash", role: .destructive) { isRemoving = true }
                }
            }
        }
        .sheet(isPresented: $isChanging) { PlanSheet(goalId: goalId) }
        .alert("Remove the plan?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive) {
                if var goal = GoalStore.shared.goal(goalId) {
                    goal.plan = nil
                    GoalStore.shared.save(goal)
                }
                dismiss()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("The goal and every day you did it stay.")
        }
    }
}

/// Makes or changes the plan of a goal that's already going.
struct PlanSheet: View {
    let goalId: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let goal = GoalStore.shared.goal(goalId) {
                PlanQuestionsScreen(goal: goal) { planned in
                    GoalStore.shared.save(planned)
                    dismiss()
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            }
        }
    }
}

/// The plan on a goal's page: what this week is about.
struct PlanCard: View {
    let goal: Goal
    let today: CalendarDay
    @State private var isMaking = false

    var body: some View {
        if let plan = goal.plan {
            let week = plan.week(on: today)
            NavigationLink {
                PlanScreen(goalId: goal.id)
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(goal.startNote(today: today) != nil ? "Your first week" : (week > plan.weeks ? "Plan finished" : "Week \(week) of \(plan.weeks)"))
                            .font(.DS.sans(size: 13, weight: .semibold))
                            .foregroundStyle(goal.color.main)
                        Text(week == 1 ? plan.firstWeek : plan.step(week: week)?.step.text ?? "Keep it going, or make a new plan.")
                            .font(.DS.sans(size: 16, weight: .semibold))
                            .foregroundStyle(Color.DS.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if let next = next(plan, week) {
                            Text(next).font(.DS.small).foregroundStyle(Color.DS.fg2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.DS.fg2).accessibilityHidden(true)
                }
                .padding(14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the whole plan.")
        } else if !goal.isPaused {
            Button { isMaking = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Want a plan?").font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink)
                        Text(PlanQuestions.find(goal.preset)?.pitch ?? "Break it into steps, week by week").font(.DS.small).foregroundStyle(Color.DS.fg2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.DS.fg2).accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $isMaking) { PlanSheet(goalId: goal.id) }
        }
    }

    private func next(_ plan: GoalPlan, _ week: Int) -> String? {
        if let until = plan.answers.until, until >= today, week <= plan.weeks {
            let day = until.date().formatted(PlanDetails.day(until))
            return PlanMaker.isRace(preset: goal.preset, name: goal.name) ? "Race day is \(day)" : "Until \(day)"
        }
        return week <= plan.milestoneWeek ? "Next: \(plan.milestone.prefix(1).lowercased() + plan.milestone.dropFirst())" : nil
    }
}

// MARK: - Parts

private struct PlanTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.DS.sans(size: 16, weight: .semibold))
            .foregroundStyle(Color.DS.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct PlanChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    init(_ title: String, isOn: Bool, action: @escaping () -> Void) {
        (self.title, self.isOn, self.action) = (title, isOn, action)
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 14, weight: .medium))
                .foregroundStyle(isOn ? Color.DS.fgOnAccent : Color.DS.ink)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 40)
                .background(isOn ? Color.DS.sage : Color.DS.bg2, in: .rect(cornerRadius: 20))
                .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One question. Tapping an answer again takes it back.
private struct PlanChoice: View {
    let title: String
    let options: [String]
    @Binding var answer: String?
    let prompt: String
    @State private var isOwn = false

    var body: some View {
        let own = answer.flatMap { options.contains($0) ? nil : $0 }
        VStack(alignment: .leading, spacing: 10) {
            PlanTitle(title)
            FlowLayout(spacing: 8, rowSpacing: 8, alignment: .leading) {
                ForEach(options, id: \.self) { option in
                    PlanChip(option, isOn: answer == option) {
                        answer = answer == option ? nil : option
                        isOwn = false
                    }
                }
                if let own { PlanChip(own, isOn: true) { answer = nil } } else {
                    PlanChip("Something else", isOn: isOwn) { withAnimation(.snappy(duration: 0.2)) { isOwn.toggle() } }
                }
            }
            if isOwn, own == nil {
                OwnAnswerField(prompt: prompt, isFocusedAtFirst: true) {
                    answer = $0
                    isOwn = false
                }
            }
        }
    }
}

private struct OwnAnswerField: View {
    let prompt: String
    var isFocusedAtFirst = false
    let onAdd: (String) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField(prompt, text: $text)
                .font(.DS.sans(size: 15))
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit(add)
                .onChange(of: text) { if text.count > 60 { text = String(text.prefix(60)) } }
                // Tapping "Make my plan" counts what was typed.
                .onChange(of: isFocused) { if !isFocused { add() } }
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add", action: add)
                    .font(.DS.sans(size: 14, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.DS.border1, lineWidth: 1) }
        .onAppear { isFocused = isFocusedAtFirst }
    }

    private func add() {
        let own = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !own.isEmpty else { return }
        text = ""
        onAdd(own)
    }
}
