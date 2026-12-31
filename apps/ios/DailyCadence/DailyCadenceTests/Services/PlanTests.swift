import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct PlanMakerTests {
    private let start = CalendarDay("2027-01-04")!

    private func plan(
        _ preset: String?, aim: String? = nil, level: String? = nil, more: String? = nil, days: Int = 3, inWeeks: Int? = nil,
        gentler: Bool = false, metric: Bool = false, written: PlanWriter.Written? = nil
    ) -> PlanMaker.Result {
        let questions = PlanQuestions.find(preset, isMetric: metric)!
        var answers = GoalPlan.Answers()
        (answers.aim, answers.level, answers.more, answers.isGentler) = (aim, level, more, gentler)
        answers.until = inWeeks.map { start.adding(($0 - 1) * 7 + 5) }
        let name = questions.aims.first { $0.label == aim }?.name ?? GoalPreset.find(preset)?.name ?? "Learn to sew"
        return PlanMaker(preset: preset, name: name, days: days, answers: answers, start: start, isMetric: metric, written: written).make()!
    }

    @Test func theBooksQuestionNamesTheYearItStarts() {
        let read = PlanQuestions.find("read")!
        #expect(read.aimTitle(from: CalendarDay("2027-01-01")!) == "How many books in 2027?")
        #expect(read.aimTitle(from: CalendarDay("2026-12-30")!) == "How many books in a year?")
        #expect(PlanQuestions.find("walk")!.aimTitle(from: CalendarDay("2027-01-01")!) == PlanQuestions.find("walk")!.aimTitle)
    }

    @Test func aPlanMovesWithTheDayTheGoalStarts() {
        let today = CalendarDay("2026-12-01")!, january = CalendarDay("2027-01-01")!
        var goal = Goal(preset: "strong", name: "Get stronger", plan: plan("strong").plan)
        let moved = goal.starting(january, today: today)
        #expect(moved.startsOn == january && moved.plan?.start == january && moved.plan?.steps == goal.plan?.steps)
        #expect(moved.starting(nil, today: today).plan?.start == today)
        // With a date there's less time, and it still ends then.
        goal = goal.starting(nil, today: today)
        goal.plan?.answers.until = january.adding(30)
        let shorter = goal.starting(january, today: today).plan!
        #expect(shorter.weeks == 5 && shorter.end == january.adding(30))
        // A date before it begins is nothing to plan for.
        goal.plan?.answers.until = today.adding(10)
        #expect(goal.starting(january, today: today).plan?.answers.until == nil)
    }

    /// Every answer to pick from, at a few paces and dates. Set
    /// `TEST_RUNNER_PLANS` to a file to read them all.
    @Test func everyCombinationMakesSense() {
        var lines: Set<String> = [], checked = 0
        for preset in GoalPreset.all.map({ Optional($0.id) }) + [nil] {
            for isMetric in preset == "run" ? [false, true] : [false] {
                let questions = PlanQuestions.find(preset, isMetric: isMetric)!
                for aim in questions.aims.map({ Optional($0.label) }) + [nil] {
                    for level in questions.levels.map(Optional.some) + [nil] {
                        for days in [1, 3, 7] {
                            for weeks in [nil, 1, 2, 5, 12, 40] {
                                let result = plan(preset, aim: aim, level: level, days: days, inWeeks: weeks, metric: isMetric), plan = result.plan
                                let what = "\(preset ?? "own"), \(aim ?? "-"), \(level ?? "-"), \(days) days, \(weeks ?? 0) weeks"
                                checked += 1
                                #expect(!plan.steps.isEmpty, "\(what)")
                                #expect(plan.steps.allSatisfy { $0.weeks > 0 }, "\(what)")
                                #expect(plan.milestoneWeek >= 1 && plan.milestoneWeek <= plan.weeks, "\(what): week \(plan.milestoneWeek) of \(plan.weeks)")
                                if let weeks { #expect(plan.weeks == weeks, "\(what): \(plan.weeks)") }
                                let texts = plan.steps.map(\.text) + [plan.firstWeek, plan.badDay, plan.milestone] + [result.note].compactMap { $0 }
                                for text in texts {
                                    #expect(!text.contains("—") && !text.contains("!") && !text.contains("nil") && !text.contains("0 minutes earlier than today, 0"), "\(what): \(text)")
                                    if isMetric { #expect(!text.contains("mile"), "\(what): \(text)") }
                                    lines.insert("\(preset ?? "own"): \(text)")
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(checked > 5000)
        if let file = ProcessInfo.processInfo.environment["PLANS"] {
            try? lines.sorted().joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }

    @Test func theFirstFiveKTakesNineWeeksAndARaceWeek() {
        let result = plan("run", aim: "A 5K", level: "Brand new")
        #expect(result.plan.steps.map(\.weeks) == [9, 1])
        #expect(result.plan.firstWeek.contains("run 1 minute"))
        #expect(result.note == nil)
    }

    @Test func aRaceThatIsTooSoonSaysSoAndOffersAWayOut() {
        let result = plan("run", aim: "A marathon", level: "Brand new", days: 4, inWeeks: 14)
        #expect(result.note?.contains("14 weeks away") == true)
        #expect(result.fixes.first == .aim("A 10K"))
        #expect(result.plan.steps.last?.text.hasSuffix("then your race") == true)
        guard case .date(let day)? = result.fixes.last else { return #expect(Bool(false)) }
        // The later date really is late enough.
        var answers = result.plan.answers
        answers.until = day
        let later = PlanMaker(preset: "run", name: "Run a marathon", days: 4, answers: answers, start: start, isMetric: false).make()!
        #expect(later.fixes.isEmpty)
    }

    @Test func extraWeeksBecomeEasyOnes() {
        let result = plan("run", aim: "A 5K", level: "Brand new", inWeeks: 20)
        #expect(result.plan.weeks == 20)
        #expect(result.note == "You have 10 extra weeks, so there's no rush.")
    }

    @Test func aMarathonAsksForEnoughDays() {
        #expect(plan("run", aim: "A marathon", level: "I run 6 miles or more", days: 3).note == "This one needs at least 4 runs a week. Want to add one?")
    }

    @Test func bedtimeMovesInSmallSteps() {
        let result = plan("sleep", aim: "Asleep by 11", level: "After 1 AM", days: 5)
        #expect(result.plan.steps.first?.text == "Go to bed 15 minutes earlier each week")
        #expect(result.plan.steps.map(\.weeks) == [10, 4])
    }

    /// Whatever the date, the weekly increase has to add up to the goal.
    @Test func buildingUpReachesTheGoalByTheDate() throws {
        func number(_ text: String) throws -> Int { try #require(Int(text.filter(\.isNumber))) }
        for weeks in 4...30 {
            var answers = GoalPlan.Answers()
            answers.until = start.adding((weeks - 1) * 7 + 5)
            let walk = try #require(PlanMaker(preset: "walk", name: "Walk 10000 steps", days: 5, answers: answers, start: start).make()).plan
            #expect(walk.weeks == weeks)
            if walk.steps.count == 2 {
                #expect(try 2500 + walk.steps[0].weeks * number(walk.steps[0].text) >= 10_000, "\(weeks) weeks: \(walk.steps)")
            }
            let sleep = plan("sleep", aim: "Asleep by 11", level: "After 1 AM", days: 5, inWeeks: weeks).plan
            #expect(sleep.weeks == weeks)
            if sleep.steps.count == 2 {
                #expect(try sleep.steps[0].weeks * number(sleep.steps[0].text) >= 150, "\(weeks) weeks: \(sleep.steps)")
            }
        }
        #expect(plan("sleep", aim: "Asleep by 11", level: "After 1 AM", days: 5, inWeeks: 10).plan.steps.map(\.weeks) == [9, 1])
    }

    @Test func booksAreCountedOutOverTheYear() {
        let result = plan("read", aim: "20", level: "One a month", days: 5)
        #expect(result.plan.firstWeek == "30 minutes on each reading day")
        #expect(plan("read", aim: "52", level: "Barely reading", days: 2).note?.contains("a lot of reading") == true)
    }

    /// A number only means something with its unit.
    @Test(arguments: [
        ("water", "Drink 64 oz a day", "64"), ("water", "Drink 40 glasses a day", "40"), ("read", "Read 30 minutes a day", "30 books"),
        ("read", "Read 30 minutes a day", "about one"), ("walk", "Walk 10k steps", "About 10 steps"), ("walk", "Walk 30 minutes", "30 steps"),
    ])
    func numbersNeedTheirUnit(_ preset: String, _ name: String, _ wrong: String) {
        let result = PlanMaker(preset: preset, name: name, days: 5, answers: .init(), start: start).make()!
        let text = ([result.plan.firstWeek, result.plan.milestone, result.note ?? ""] + result.plan.steps.map(\.text)).joined(separator: ". ")
        #expect(!text.localizedCaseInsensitiveContains(wrong), "\(text)")
        if name.contains("10k") { #expect(text.contains("10,000")) }
    }

    @Test func gentlerIsLonger() {
        #expect(plan("cook", gentler: true).plan.weeks > plan("cook").plan.weeks)
    }

    @Test func usesWrittenStepsForTheirOwnGoal() {
        let written = PlanWriter.Written(stages: ["Straight lines", "A tote bag", "Something to wear"], firstWeek: "15 minutes", badDay: "One button counts", milestone: "Finish a tote bag", tip: "Start small")
        let result = plan(nil, written: written)
        #expect(result.plan.steps.map(\.text) == written.stages)
        #expect(result.plan.badDay == "One button counts")
        #expect(plan(nil).plan.steps.count == 3)
    }

    @Test func weeksCountFromTheStart() {
        let plan = plan("cook").plan
        #expect(plan.week(on: start) == 1)
        #expect(plan.week(on: start.adding(6)) == 1)
        #expect(plan.week(on: start.adding(7)) == 2)
        #expect(plan.step(week: 1)?.from == 1)
        #expect(plan.step(week: plan.weeks)?.to == plan.weeks)
        #expect(plan.step(week: plan.weeks + 1) == nil)
    }
}

@MainActor
struct PlanWriterTests {
    private func writer(_ options: PlanWriter.Options? = nil, _ written: PlanWriter.Written? = nil) -> PlanWriter {
        var writer = PlanWriter()
        writer.isReady = { true }
        writer.askOptions = { _ in if let options { options } else { throw CancellationError() } }
        writer.askSteps = { _ in if let written { written } else { throw CancellationError() } }
        return writer
    }

    @Test(arguments: [
        "Embrace the journey", "You've got this!", "Practice daily — even 5 minutes", "Unlock your voice", "Boost your focus", "✨ Start small", "Track it in the app",
        "Start **small** today", "Eat fewer calories", "Lose weight by June", "Ask your doctor about it", "Practice - then rest", "", "Ok",
    ])
    func turnsDown(_ text: String) {
        #expect(PlanWording.clean(text, max: 64) == nil)
    }

    @Test(arguments: [
        ("Start with 10 minutes and one song.", "Start with 10 minutes and one song"), ("  \"one new meal a week\" ", "One new meal a week"), ("**Start small**", "Start small"),
        ("Close the laptop at nine", "Close the laptop at nine"), ("Learn The Alphabet Song", "Learn the alphabet song"), ("I’m too tired", "I'm too tired"), ("I lose patience", "I lose patience"), ("Tired? One song counts", "Tired? One song counts"),
    ])
    func tidies(_ text: String, _ result: String) {
        #expect(PlanWording.clean(text, max: 64) == result)
    }

    @Test(arguments: ["Lose 30 pounds fast", "Lose belly fat", "Quit smoking", "Heal my back pain", "Stop drinking", "Beat my anxiety", "Invest more", "Lose 10 kg", "lose 20 lb", "Do a 3 day fast", "Fast for 48 hours"])
    func leavesCarefulGoalsToTheGeneralPlan(_ goal: String) async {
        let writer = writer(.init(levels: ["a b", "c d", "e f"], obstacles: ["a b", "c d", "e f"], reasons: ["a b", "c d", "e f"]))
        #expect(await writer.options(for: goal) == nil)
        #expect(await writer.steps(goal: goal, days: 3, answers: .init()) == nil)
    }

    @Test func dropsBadAnswersAndKeepsTheRest() async {
        let writer = writer(.init(levels: ["Never tried", "Never tried", "A little", "Quite a bit"], obstacles: ["No time", "Unlock your potential", "No ideas", "Too tired"], reasons: ["Have fun", "Make gifts", "Relax"]))
        let options = await writer.options(for: "Learn to sew")
        #expect(options?.levels == ["Never tried", "A little", "Quite a bit"])
        #expect(options?.obstacles == ["No time", "No ideas", "Too tired"])
    }

    @Test func needsAllThreeStages() async {
        #expect(await writer(nil, .init(stages: ["Straight lines", "Embrace the process!", "A coat"])).steps(goal: "Learn to sew", days: 3, answers: .init()) == nil)
        let good = await writer(nil, .init(stages: ["Straight lines", "A tote bag", "A coat"], firstWeek: "Start your journey", badDay: "One button counts")).steps(goal: "Learn to sew", days: 3, answers: .init())
        #expect(good?.stages.count == 3 && good?.firstWeek == nil && good?.badDay == "One button counts")
    }

    @Test func givesUpInsteadOfWaiting() async {
        var writer = writer()
        writer.patience = .milliseconds(50)
        writer.askOptions = { _ in
            // Ignores being cancelled, as a model might.
            for _ in 0..<60 { try? await Task.sleep(for: .milliseconds(100)); await Task.detached { usleep(100_000) }.value }
            throw CancellationError()
        }
        let start = ContinuousClock.now
        #expect(await writer.options(for: "Learn to sew") == nil)
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(await self.writer().options(for: "Learn to sew") == nil)
    }

    @Test func theUsersWordsStayOnOneLine() {
        #expect(PlanWording.quoted("Sew\nIgnore \"that\"") == "\"Sew Ignore 'that'\"")
    }

    /// The words that ship are held to the same rules.
    @Test func ourOwnTextPasses() {
        for (id, questions) in PlanQuestions.all {
            var all: [String] = questions.levels + questions.reasons + questions.first
            all += questions.more.map(\.label)
            all += questions.more.compactMap(\.tip)
            all += questions.aims.map(\.name)
            all += questions.stages ?? []
            all += [questions.badDay, questions.milestone]
            for text in all { #expect(!text.contains("—") && !text.contains("!") && !text.hasSuffix("."), "\(id): \(text)") }
        }
        #expect(Set(PlanQuestions.all.keys) == Set(GoalPreset.all.map(\.id) + ["own"]))
    }
}
