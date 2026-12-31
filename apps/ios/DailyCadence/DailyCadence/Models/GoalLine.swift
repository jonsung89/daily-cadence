import Foundation

/// The one small line about goals that Today shows a few times a year.
struct GoalLine: Identifiable, Equatable {
    enum Kind: Equatable {
        /// For someone without a goal.
        case start
        /// A look at January, for a goal begun around New Year.
        case january(Goal, isQuiet: Bool)
        /// A look at the year so far, once, in early March.
        case year(Goal)
    }

    /// What it's shown for, like "2027 newYear". Once it's been put away it
    /// stays away for that occasion.
    let id: String
    let kind: Kind
    let text: String
    let symbol: String

    var goal: Goal? {
        switch kind {
        case .start: nil
        case .january(let goal, _), .year(let goal): goal
        }
    }

    // MARK: - Without a goal

    /// Which line to show to someone without a goal, and for which year.
    static func occasion(on day: CalendarDay, region: String?) -> (word: String, year: Int)? {
        switch (day.month, day.day) {
        case (12, 26...): return ("newYear", day.year + 1)
        case (1, ...10): return ("newYear", day.year)
        case (1, ...20): return ("midJanuary", day.year)
        case (1, _), (2, ...10): return ("lateJanuary", day.year)
        default: break
        }
        guard let season = season(on: day, region: region) else { return nil }
        return (season, day.year)
    }

    static func start(on day: CalendarDay, region: String?, words: GoalWords) -> GoalLine? {
        guard let (word, year) = occasion(on: day, region: region) else { return nil }
        let symbol = switch word {
        case "spring": "leaf"
        case "summer": "sun.max"
        case "fall", "autumn": "wind"
        default: "sparkles"
        }
        return GoalLine(id: "\(year) \(word)", kind: .start, text: words.line(word, ["year": String(year)]), symbol: symbol)
    }

    /// The first weeks of a season where the person lives. Southern summer
    /// begins too close to New Year to have a line of its own.
    private static func season(on day: CalendarDay, region: String?) -> String? {
        guard let region, !noSeasons.contains(region) else { return nil }
        let isSouth = south.contains(region), fall = ["US", "CA"].contains(region) ? "fall" : "autumn"
        switch (day.month, day.day) {
        case (3, 20...), (4, ...20): return isSouth ? "autumn" : "spring"
        case (6, 20...), (7, ...20): return isSouth ? nil : "summer"
        case (9, 20...), (10, ...20): return isSouth ? "spring" : fall
        default: return nil
        }
    }

    private static let south: Set<String> = ["AU", "NZ", "ZA", "AR", "CL", "UY", "PY", "LS", "SZ"]
    /// Close enough to the equator that people don't talk about spring.
    private static let noSeasons: Set<String> = [
        "SG", "MY", "ID", "PH", "TH", "VN", "KH", "LA", "MM", "BN", "TL", "PG", "FJ", "WS", "TO", "VU", "SB", "GU", "MV", "LK", "IN", "BD",
        "BR", "EC", "CO", "VE", "GY", "SR", "GF", "PE", "BO", "PA", "CR", "NI", "HN", "SV", "GT", "BZ",
        "CU", "DO", "HT", "JM", "PR", "TT", "BB", "BS", "LC", "VC", "GD", "AG", "DM", "KN", "AW", "CW",
        "NG", "GH", "CI", "SN", "GM", "ML", "BF", "BJ", "TG", "SL", "LR", "GN", "GW", "CV", "NE", "TD", "CM", "CF", "GA", "GQ", "CG", "CD", "ST",
        "KE", "UG", "TZ", "RW", "BI", "ET", "ER", "DJ", "SO", "SS", "SD", "AO", "ZM", "MW", "MZ", "MG", "MU", "SC", "KM", "RE", "ZW", "BW", "NA",
        "YE", "OM", "AE", "QA", "BH", "SA", "KW",
    ]

    // MARK: - With a goal

    /// Begun between mid December and mid January.
    static func isNewYearGoal(_ goal: Goal, year: Int) -> Bool {
        guard let from = CalendarDay("\(year - 1)-12-15"), let to = CalendarDay("\(year)-01-15") else { return false }
        return !goal.isPaused && (from...to).contains(goal.firstDay)
    }

    /// The New Year goal that was done most, or the first one made.
    static func newYearGoal(_ goals: [Goal], year: Int, done: (Goal) -> Int) -> Goal? {
        goals.filter { isNewYearGoal($0, year: year) }.reversed().max { done($0) < done($1) }
    }

    static func isLateJanuary(_ day: CalendarDay) -> Bool { (day.month == 1 && day.day >= 25) || (day.month == 2 && day.day <= 5) }
    static func isEarlyMarch(_ day: CalendarDay) -> Bool { day.month == 3 && day.day <= 10 }

    /// - Parameter done: The days it was done in January.
    static func january(_ goal: Goal, done: Int, today: CalendarDay, words: GoalWords) -> GoalLine? {
        guard isLateJanuary(today), let first = CalendarDay("\(today.year)-01-01"), let last = CalendarDay("\(today.year)-01-31") else { return nil }
        let calendar = CalendarDay.gregorian, start = max(first, goal.firstDay)
        let days = (calendar.dateComponents([.day], from: start.date(), to: min(today, last).date()).day ?? 0) + 1
        // Less than half of what they set out to do.
        let isQuiet = Double(done) < Double(days) / 7 * Double(goal.target) / 2
        let when = today.month == 1 ? "this month" : "in \(GoalSummary.name(ofMonth: first))"
        return GoalLine(
            id: "\(today.year) january", kind: .january(goal, isQuiet: isQuiet),
            text: words.goal(goal, isQuiet ? "quiet" : "month", ["days": GoalSummary.count(done, "day", "days"), "when": when]),
            symbol: goal.symbol
        )
    }

    static func march(_ goal: Goal, _ summary: GoalSummary, done: Int, today: CalendarDay) -> GoalLine? {
        guard isEarlyMarch(today), done >= 5, let text = summary.line else { return nil }
        return GoalLine(id: "\(today.year) march", kind: .year(goal), text: text, symbol: goal.symbol)
    }
}
