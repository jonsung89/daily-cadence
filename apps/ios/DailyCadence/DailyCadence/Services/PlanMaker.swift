import Foundation

/// Makes a plan from the answers. The outlines are fixed and known to work,
/// so this needs no network and always gives the same plan.
struct PlanMaker {
    /// Something that would fix a date that's too soon.
    enum Fix: Hashable {
        case aim(String)
        case date(CalendarDay)
    }

    struct Result: Hashable {
        var plan: GoalPlan
        /// Worth knowing before starting, like a date that's close.
        var note: String?
        var fixes: [Fix] = []
    }

    private struct Draft {
        var steps: [(Int, String)]
        var first: String
        var milestone: (Int, String)
        var note: String?
        var fixes: [Fix] = []
        /// The steps already end on the date.
        var fits = false
    }

    let preset: String?
    /// What the goal is called now.
    let name: String
    /// Days a week.
    let days: Int
    let answers: GoalPlan.Answers
    let start: CalendarDay
    var isMetric = PlanQuestions.isMetric
    /// Steps written for this goal, in place of the general ones.
    var written: PlanWriter.Written?

    /// Weeks until the date, counting the one it's in.
    private var until: Int? {
        answers.until.flatMap { day in
            let days = CalendarDay.gregorian.dateComponents([.day], from: start.date(), to: day.date()).day ?? 0
            return days > 0 ? days / 7 + 1 : nil
        }
    }

    private var questions: PlanQuestions? { PlanQuestions.find(preset, isMetric: isMetric) }
    /// How far along they are, `nil` when they skipped it or used their own words.
    private var level: Int? { questions?.levels.firstIndex { $0 == answers.level } }
    private var isStarting: Bool { (level ?? 0) <= 1 }
    private var aim: PlanQuestions.Aim? { questions?.aims.first { $0.label == answers.aim } }

    static func isRace(preset: String?, name: String) -> Bool {
        preset == "run" && name.range(of: "5k|10k|marathon|race", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A plan for a goal that now begins on another day. With a date to work
    /// toward there's more or less time, so its steps are made again.
    static func moved(_ plan: GoalPlan, to start: CalendarDay, for goal: Goal) -> GoalPlan {
        var plan = plan
        plan.start = start
        guard let until = plan.answers.until else { return plan }
        // Over before it begins. Nothing left to plan for.
        if until <= start { plan.answers.until = nil }
        let written = PlanWriter.Written(stages: plan.steps.map(\.text), firstWeek: plan.firstWeek, badDay: plan.badDay, milestone: plan.milestone, tip: plan.tip)
        return PlanMaker(preset: goal.preset, name: goal.name, days: goal.target, answers: plan.answers, start: start, written: written).make()?.plan ?? plan
    }

    func make() -> Result? {
        guard let questions else { return nil }
        let usual = aim?.weeks ?? questions.weeks[isStarting ? 0 : 1]
        var draft = switch preset {
        case "run": run()
        case "read": read(questions)
        case "sleep": sleep(questions, usual)
        case "walk": walk(questions, usual)
        case "water": water(questions, usual)
        default: general(questions, until ?? usual)
        }

        // Ends the steps on the date.
        if let until, !draft.fits {
            draft.steps = Array(draft.steps.prefix(until))
            var sum = draft.steps.reduce(0) { $0 + $1.0 }
            if sum > until {
                while sum > until, let longest = draft.steps.indices.max(by: { draft.steps[$0].0 < draft.steps[$1].0 }) {
                    draft.steps[longest].0 -= 1
                    sum -= 1
                }
                if Double(until) * 1.6 < Double(usual), draft.note == nil { draft.note = "That date is close, so this covers the most useful parts first." }
            } else if !draft.steps.isEmpty {
                draft.steps[draft.steps.count - 1].0 += until - sum
            }
        }
        draft.steps.removeAll { $0.0 <= 0 }

        // A milestone has to be possible at this many days a week.
        let days = max(1, days)
        func after(_ times: Int) -> Int { Int((Double(times) / Double(days)).rounded(.up)) }
        if draft.milestone.1.hasPrefix("Ten ") || draft.milestone.1.hasPrefix("First 10") { draft.milestone.0 = after(10) }
        if draft.milestone.1.hasPrefix("Five nights") { draft.milestone.0 = after(5) }
        if draft.milestone.1.hasPrefix("Two hours") { draft.milestone.0 = after(12) }
        if preset == "lang" { draft.milestone.0 = isStarting ? 8 : 3 }
        if preset == "music" { draft.milestone.0 = isStarting ? 6 : 3 }
        let total = draft.steps.reduce(0) { $0 + $1.0 }
        if draft.milestone.0 > total { draft.milestone = ((total + 1) / 2, "Halfway there") }

        if answers.isGentler, until == nil {
            draft.steps = draft.steps.map { (Int((Double($0.0) * 1.3).rounded(.up)), $0.1) }
            draft.milestone.0 = Int((Double(draft.milestone.0) * 1.3).rounded(.up))
        }

        let tip = questions.more.first { $0.label == answers.more }?.tip ?? written?.tip
        return Result(
            plan: GoalPlan(
                start: start, answers: answers, steps: draft.steps.map { .init(weeks: $0.0, text: $0.1) },
                firstWeek: draft.first, badDay: written?.badDay ?? questions.badDay,
                milestone: draft.milestone.1, milestoneWeek: draft.milestone.0, tip: tip
            ),
            note: draft.note, fixes: draft.fixes
        )
    }

    // MARK: - Any goal

    /// Three stages over the weeks there are: about a third, then longer,
    /// then what's left.
    private static func cut(_ weeks: Int, _ stages: [String]) -> [(Int, String)] {
        guard weeks >= 4 else { return stages.prefix(weeks).map { (1, $0) } }
        let a = max(1, Int((Double(weeks) * 0.3).rounded())), b = max(1, Int((Double(weeks) * 0.4).rounded()))
        return Array(zip([a, b, weeks - a - b], stages))
    }

    private func general(_ questions: PlanQuestions, _ weeks: Int) -> Draft {
        let stages = written?.stages ?? questions.stages ?? PlanQuestions.find(nil)?.stages ?? []
        return Draft(
            steps: Self.cut(weeks, stages), first: written?.firstWeek ?? questions.first[isStarting ? 0 : 1],
            milestone: (3, written?.milestone ?? questions.milestone)
        )
    }

    // MARK: - Running

    /// Follows the shape of well-known beginner plans: about nine weeks from
    /// nothing to thirty minutes, ten to twelve more for a half, and a long
    /// build on top of a base for a marathon. It ends with an easier stretch.
    private func run(as other: String? = nil) -> Draft {
        let level = level ?? 0
        let text = (other ?? "\(answers.aim ?? "") \(name)").lowercased()
        let isHalf = text.contains("half"), isFull = !isHalf && text.contains("marathon"), isTen = text.contains("10k")
        let isMile = text.contains("mile") || text.contains("2 km"), isFast = text.contains("fast"), isFive = text.contains("5k")
        func distance(_ text: String) -> String { isMetric ? PlanQuestions.metric(text) : text }

        var steps: [(Int, String)] = []
        let base = [9, 9, 6, 4, 0, 0][level]
        if isMile, !isHalf, !isFull, !isTen, !isFive {
            steps = [([4, 3, 2, 1, 1, 1][level], "Mix running and walking, a bit more running each week"), (2, "Run one full mile, slow and steady"), (2, "Do it again until it feels easy")]
        } else {
            if base > 0 { steps.append((base, level < 2 ? "Run and walk, up to 30 minutes of running" : "Easy runs, up to 3 miles without stopping")) }
            if isFull {
                if level < 5 { steps.append((level == 4 ? 8 : 12, "Build a base, with a long run of 6 miles")) }
                steps += [(15, "One long run a week, from 6 up to 20 miles"), (3, "Shorter runs so your legs are fresh, then race")]
            } else if isHalf {
                steps += [(level > 4 ? 8 : 10, "One long run a week, from \(level > 4 ? 6 : 3) up to 10 miles"), (2, "Shorter runs so your legs are fresh, then race")]
            } else if isTen {
                steps += [(level > 4 ? 4 : 7, level > 4 ? "One faster run a week" : "One longer run a week, from 3 up to 6 miles"), (1, "An easy week, then your 10K")]
            } else if isFast {
                steps += [(4, "Easy runs, plus a few short quick ones"), (5, "One faster run a week, the rest easy"), (1, "An easy week, then time yourself")]
            } else if isFive {
                steps.append(level > 3 ? (4, "One faster run a week") : (1, "An easy week, then your 5K"))
            } else {
                steps += [(4, "Keep your runs easy"), (4, "Make one of them a little longer")]
            }
        }

        let start = "Walk 5 minutes. Then run 1 minute, walk 90 seconds, 8 times"
        let first = [start, start, "One easy mile. Walk whenever you need to", "Two easy miles, slow enough to talk", "Three easy miles, slow enough to talk", "Four easy miles, slow enough to talk"][level]
        let isLong = isHalf || isFull
        let milestone: (Int, String) = isMile ? (2, "Half a mile without stopping") : [
            (5, "20 minutes without stopping"), (5, "20 minutes without stopping"), (3, "2 miles without stopping"), (3, "3 miles without stopping"),
            isLong ? (4, "6 miles, a new longest run") : (3, "Your fastest mile yet"), isLong ? (4, "8 miles in one go") : (3, "Your fastest mile yet"),
        ][level]

        let need = isFull ? 4 : isHalf ? 3 : 0
        var note: String?
        if days < need { note = "This one needs at least \(need) runs a week. Want to add \(need - days == 1 ? "one" : "\(need - days)")?" }
        else if days > 4, level < 4 { note = "Rest is when you get stronger. 3 or 4 days is plenty to start." }
        else if isFull, level < 3 { note = "A big one from here. A 10K on the way makes a good checkpoint." }

        var fixes: [Fix] = [], shownMilestone = milestone
        let sum = steps.reduce(0) { $0 + $1.0 }
        if other == nil, let until {
            let isRace = Self.isRace(preset: preset, name: "\(answers.aim ?? "") \(name)")
            if until > sum {
                let extra = until - sum
                if extra < 3 || base == 0 { steps[0].0 += extra } else { steps.insert((extra, "Easy runs to keep the habit. No rush"), at: 1) }
                if extra > 2 { note = "You have \(extra) extra weeks, so there's no rush." }
            } else if Double(until) >= Double(sum) * 0.8 {
                for _ in 0..<(sum - until) {
                    guard let longest = steps.indices.dropLast().max(by: { steps[$0].0 < steps[$1].0 }) else { break }
                    steps[longest].0 -= 1
                }
                if sum > until { note = "A little tight. This usually takes \(sum) weeks, so try not to miss the long runs." }
            } else {
                let what = isFull ? "a marathon" : isHalf ? "a half marathon" : isTen ? "a 10K" : isFive ? "a 5K" : "this"
                note = "That's \(until) \(until == 1 ? "week" : "weeks") away. From where you are, \(what) usually takes about \(sum). "
                    + (isLong ? "This plan mixes running and walking, and it would still be a big ask." : "So this plan mixes running and walking.")
                let smaller = [("A half marathon", isFull), ("A 10K", isFull || isHalf), ("A 5K", isFull || isHalf || isTen)].first { option in
                    option.1 && Double(run(as: option.0).steps.reduce(0) { $0 + $1.0 }) * 0.8 <= Double(until)
                }
                if let smaller { fixes.append(.aim(smaller.0)) }
                fixes.append(.date(self.start.adding((sum - 1) * 7 + 5)))
                steps = until > 1 ? [(until - 1, "Run and walk, a little farther each week")] : []
                steps.append((1, "A few short, easy days, then \(isRace ? "your race" : "your day")"))
                if shownMilestone.0 >= until { shownMilestone = ((until + 1) / 2, "10 minutes without stopping") }
            }
        }
        return Draft(steps: steps.map { ($0.0, distance($0.1)) }, first: distance(first), milestone: (shownMilestone.0, distance(shownMilestone.1)), note: note, fixes: fixes, fits: true)
    }

    // MARK: - Reading

    private func read(_ questions: PlanQuestions) -> Draft {
        guard let books = name.number(of: "books?") ?? answers.aim.flatMap({ Int($0) ?? $0.number(of: "books?") }), 1...366 ~= books else {
            return Draft(steps: [(8, "Short books you are excited about"), (34, "Always have the next one ready"), (8, "Try something you would not usually pick")],
                         first: questions.first[isStarting ? 0 : 1], milestone: (3, questions.milestone))
        }
        let weeks = until ?? 50, each = Double(weeks) / Double(books), now = [2, 5, 12, 26][level ?? 0]
        let pace = each >= 1.75 ? "one every \(Int(each.rounded())) weeks" : each >= 0.75 ? "about one a week" : "about \(Int((1 / each).rounded())) a week"
        // Six hours a book, in steps of five minutes.
        let minutes = max(10, Int((Double(books) * 360 / Double(weeks) / Double(max(1, days)) / 5).rounded()) * 5)
        let real = max(1, 45 * days * weeks / 360)
        var note: String?
        if minutes > 90 { note = "That's a lot of reading in the time there is. At 45 minutes a day you'd get through about \(real == 1 ? "one book" : "\(real) books")." }
        else if level != nil, books > now * 3 { note = "That's a big jump from where you are. \(now * 2) books would still double it." }
        else if minutes > 60 { note = "That's about \(minutes) minutes a day. More days would make each one shorter." }
        return Draft(steps: [(8, "Short books you are excited about"), (34, minutes > 90 ? "Always have the next one ready" : "Keep the pace, \(pace)"), (8, "A little spare time to catch up")],
                     first: "\(minutes > 90 ? 45 : minutes) minutes on each reading day", milestone: (max(2, Int(each.rounded(.up))), "Finish your first book"), note: note)
    }

    // MARK: - Sleep

    private func sleep(_ questions: PlanQuestions, _ usual: Int) -> Draft {
        let bed = ["Asleep by 10": 22.0, "Asleep by 11": 23.0, "Asleep by midnight": 24.0][answers.aim ?? ""]
        guard let bed, let level, level < 4 else {
            return Draft(steps: Self.cut(until ?? usual, ["Same wake-up time every day", "A quiet half hour before bed", "Hold it, weekends too"]),
                         first: questions.first[isStarting ? 0 : 1], milestone: (3, questions.milestone))
        }
        let gap = [25.5, 24.5, 23.5, 22.75][level] - bed
        guard gap > 0 else {
            return Draft(steps: [(4, "Keep the time you have, weekends too")], first: "Same bedtime every night", milestone: (2, "Two steady weeks"),
                         note: "You're already there, so this one is about keeping it.")
        }
        let weeks = fit(Int((gap * 4).rounded(.up))), step = Int((gap * 12 / Double(weeks)).rounded(.up)) * 5
        guard step <= 30 else {
            let total = until ?? weeks
            return Draft(steps: [(total, "Go to bed 30 minutes earlier each week")], first: "30 minutes earlier than you do now",
                         milestone: (min(3, weeks), "Asleep \(min(Int(gap * 60), 90)) minutes earlier than today"),
                         note: "That date is a bit soon. This gets you about \(total * 30) minutes earlier by then, and you can keep going after.")
        }
        return Draft(steps: [(weeks, "Go to bed \(step) minutes earlier each week"), (hold(after: weeks) ?? 4, "Hold it, weekends too")], first: "\(step) minutes earlier than you do now",
                     milestone: weeks < 3 ? (weeks, "You reach your new bedtime") : (3, "Asleep \(min(Int(gap * 60), step * 3)) minutes earlier than today"), fits: true)
    }

    // MARK: - Walking and water

    private func walk(_ questions: PlanQuestions, _ usual: Int) -> Draft {
        if let to = name.number(of: "steps"), 1000...40_000 ~= to {
            func number(_ n: Int) -> String { n.formatted(.number) }
            let from = [2500, 4000, 6000, 8000][level ?? 0]
            guard to > from else {
                return Draft(steps: [(4, "Keep the steps you have, weekends too")], first: "About \(number(to)) steps a day", milestone: (2, "Two steady weeks"),
                             note: "You're already there, so this one is about keeping it.")
            }
            let weeks = fit(max(2, (to - from + 499) / 500)), up = max(500, (Int((Double(to - from) / Double(weeks) / 100).rounded(.up))) * 100)
            if up > 1500 {
                let total = until ?? weeks, half = (total + 1) / 2
                return Draft(steps: [(total, "Add about \(number(1500)) steps a day each week")], first: "About \(number(from + 1500)) steps a day",
                             milestone: (half, "\(number(from + 1500 * half)) steps a day"),
                             note: "That date is a bit soon. This gets you to about \(number(min(to, from + 1500 * total))) steps by then, and you can keep going after.")
            }
            return Draft(steps: [(weeks, "Add about \(number(up)) steps a day each week"), (hold(after: weeks) ?? 3, "Hold \(number(to)) until it feels normal")],
                         first: "About \(number(min(to, from + up))) steps a day", milestone: ((weeks + 1) / 2, "\(number((from + to) / 1000 * 500)) steps a day"), fits: true)
        }
        let isHike = name.localizedCaseInsensitiveContains("hike")
        let stages = isHike ? ["Flat walks, 30 minutes", "One longer walk a week, with hills", "Your hiking shoes and a full pack"]
            : ["10 minutes, same time each day", "Add 5 minutes a week, up to 30", "Find two routes you like"]
        return Draft(steps: Self.cut(until ?? usual, stages), first: questions.first[isStarting ? 0 : 1], milestone: (3, isHike ? "One hour without a break" : questions.milestone))
    }

    private func water(_ questions: PlanQuestions, _ usual: Int) -> Draft {
        let from = [1, 2, 4, 2][level ?? 0]
        // More than a dozen glasses isn't safe to build up to.
        guard let to = name.number(of: "glass(?:es)?|cups?"), to > from, to <= 12 else {
            return Draft(steps: Self.cut(until ?? usual, ["One glass before your coffee", "One with every meal", "A bottle that goes where you go"]),
                         first: questions.first[0], milestone: (3, questions.milestone))
        }
        let weeks = fit(to - from)
        return Draft(steps: [(weeks, weeks < to - from ? "Add a glass every few days" : "Add one glass a day each week"), (hold(after: weeks) ?? 3, "Hold \(to) glasses until it feels normal")],
                     first: "\(from + 1) glasses a day", milestone: (max(1, (weeks + 1) / 2), "\(from + (to - from + 1) / 2) glasses a day"), fits: true)
    }

    /// Weeks to build up in, leaving the last one before the date to hold it.
    private func fit(_ weeks: Int) -> Int { until.map { max(1, min(weeks, $0 - 1)) } ?? max(1, weeks) }

    /// Weeks left until the date once the build-up is done. The build-up is
    /// worked out for its number of weeks, so it's never cut to fit.
    private func hold(after weeks: Int) -> Int? { until.map { max(0, $0 - weeks) } }
}

private extension String {
    /// 20 in "Read 20 books", 10000 in "Walk 10k steps". The unit has to be
    /// there: "Read 30 minutes a day" isn't 30 books.
    func number(of unit: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "(?<![\\d.])(\\d+(?:\\.\\d+)?)\\s*(k?)\\s+(?:[a-z]+\\s+)?(?:\(unit))\\b", options: .caseInsensitive) else { return nil }
        let text = replacingOccurrences(of: ",", with: "")
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text), let number = Double(text[range]), number < 1_000_000 else { return nil }
        return Int((number * (match.range(at: 2).length > 0 ? 1000 : 1)).rounded())
    }
}
