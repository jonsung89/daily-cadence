import Foundation

/// How to get to a goal, week by week. Not every goal needs one.
struct GoalPlan: Codable, Hashable {
    struct Step: Codable, Hashable {
        var weeks: Int
        var text: String
    }

    /// What was answered, so the plan can be changed later.
    struct Answers: Codable, Hashable {
        /// What they picked, as shown. Their own words count the same.
        var aim: String?
        var level: String?
        var more: String?
        var reasons: [String] = []
        /// The day it's for, like a race or a trip.
        var until: CalendarDay?
        var isGentler = false
    }

    /// The day it begins. Weeks count from here.
    var start: CalendarDay
    var answers: Answers
    var steps: [Step]
    var firstWeek: String
    /// Still counts when the day goes wrong.
    var badDay: String
    var milestone: String
    var milestoneWeek: Int
    /// Goes with what they said gets in the way.
    var tip: String?

    var weeks: Int { steps.reduce(0) { $0 + $1.weeks } }

    /// The week `day` is in, from 1. More than `weeks` once it's over.
    func week(on day: CalendarDay) -> Int {
        let days = CalendarDay.gregorian.dateComponents([.day], from: start.date(), to: day.date()).day ?? 0
        return max(0, days) / 7 + 1
    }

    /// The step a week belongs to, and its first and last week.
    func step(week: Int) -> (step: Step, from: Int, to: Int)? {
        var from = 1
        for step in steps {
            if week < from + step.weeks { return (step, from, from + step.weeks - 1) }
            from += step.weeks
        }
        return nil
    }

    var end: CalendarDay { answers.until ?? start.adding(weeks * 7 - 1) }

    static func weeks(_ from: Int, _ to: Int) -> String { from == to ? "Week \(from)" : "Weeks \(from) to \(to)" }
}

/// The questions behind a plan, with the answers to pick from.
struct PlanQuestions: Decodable, Hashable {
    struct Aim: Decodable, Hashable {
        var label: String
        /// What the goal is called with this picked.
        var name: String
        var weeks: Int?
    }

    struct More: Decodable, Hashable {
        var label: String
        var tip: String?
        /// A time of day, for the reminder.
        var minutes: Int?
    }

    /// Shown under "Want a plan?".
    var pitch: String?
    var aimTitle: String?
    /// The same for a goal that begins with a year, which goes in for `%@`.
    var yearAimTitle: String?
    var aims: [Aim]
    var levelTitle: String
    var levels: [String]
    var moreTitle: String
    var more: [More]
    var reasons: [String]
    /// How long it usually takes, starting out and with some experience.
    var weeks: [Int]
    var first: [String]
    var badDay: String
    var milestone: String
    var stages: [String]?

    func aimTitle(from start: CalendarDay) -> String? {
        guard let yearAimTitle, start.month == 1, start.day == 1 else { return aimTitle }
        return yearAimTitle.replacingOccurrences(of: "%@", with: String(start.year))
    }

    static let all: [String: PlanQuestions] = {
        guard let url = Bundle.main.url(forResource: "goal-plans", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: PlanQuestions].self, from: data)) ?? [:]
    }()

    static func find(_ preset: String?, isMetric: Bool = Self.isMetric) -> PlanQuestions? {
        guard var found = all[preset ?? "own"] ?? all["own"] else { return nil }
        guard isMetric, preset == "run" else { return found }
        found.aims = found.aims.map { .init(label: metric($0.label), name: metric($0.name), weeks: $0.weeks) }
        found.levels = found.levels.map(metric)
        found.first = found.first.map(metric)
        found.milestone = metric(found.milestone)
        return found
    }

    static var isMetric: Bool { Locale.current.measurementSystem == .metric }

    /// Running distances in round kilometers.
    nonisolated static func metric(_ text: String) -> String {
        [("One mile, no stopping", "2 km, no stopping"), ("Run one mile", "Run 2 km"), ("I can run a mile", "I can run 2 km"), ("I can run 2 miles", "I can run 3 km"),
         ("I run 3 to 5 miles", "I run 5 to 8 km"), ("I run 6 miles or more", "I run 10 km or more"), ("Half a mile", "1 km"), ("one full mile", "2 km"),
         ("One easy mile", "An easy 2 km"), ("Two easy miles", "An easy 3 km"), ("Three easy miles", "An easy 5 km"), ("Four easy miles", "An easy 6 km"),
         ("fastest mile", "fastest kilometer"), ("1 mile", "2 km"), ("20 miles", "32 km"), ("10 miles", "16 km"), ("8 miles", "13 km"), ("6 miles", "10 km"),
         ("3 miles", "5 km"), ("2 miles", "3 km"), ("from 3 up", "from 5 up"), ("from 6 up", "from 10 up")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}
