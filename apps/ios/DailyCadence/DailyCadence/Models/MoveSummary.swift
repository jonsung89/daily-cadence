import Foundation

/// Every run or walk there is, over all years, with or without a goal.
///
/// A day checked off for a goal without a note counts as one run with no
/// distance. A day that has both is only counted once, by its notes.
struct MoveSummary: Equatable {
    struct Year: Equatable, Identifiable {
        var id: Int { year }
        let year: Int
        var meters = 0.0
        var count = 0
        /// By month, January first.
        var monthMeters = [Double](repeating: 0, count: 12)
        var monthCounts = [Int](repeating: 0, count: 12)
    }

    /// What a goal knows about the days it was done.
    struct Checked: Equatable {
        /// The days that are on the phone.
        var days: Set<CalendarDay>
        /// How many there are in each month, older ones included.
        var months: [CalendarDay: Int]
    }

    let source: GoalSource
    /// Newest first.
    let years: [Year]
    /// The last weeks, in miles or kilometers, or in times when none of them
    /// has a distance. Empty when there was nothing in them.
    let weeks: [GoalSummary.Week]
    let title: String
    let detail: String

    static func make(
        _ source: GoalSource, notes: [LookBackNote], checked: [Checked] = [], today: CalendarDay,
        usesMiles: Bool = Locale.current.measurementSystem == .us, calendar: Calendar = .current
    ) -> MoveSummary? {
        let moves = notes.compactMap { note -> (day: CalendarDay, meters: Double)? in
            let day = CalendarDay(note.occurredAt)
            return note.distances?[source.rawValue].flatMap { day <= today ? (day, $0) : nil }
        }
        let noted = Set(moves.map(\.day))
        let extra = checked.reduce(into: Set<CalendarDay>()) { $0.formUnion($1.days) }.filter { $0 <= today && !noted.contains($0) }

        var years: [Int: Year] = [:]
        func add(_ day: CalendarDay, meters: Double, count: Int = 1) {
            var year = years[day.year] ?? Year(year: day.year)
            year.meters += meters
            year.count += count
            year.monthMeters[day.month - 1] += meters
            year.monthCounts[day.month - 1] += count
            years[day.year] = year
        }
        for move in moves { add(move.day, meters: move.meters) }
        for day in extra { add(day, meters: 0) }
        // Months from long ago are only known as a number of days. The ones
        // with a note are most likely among them.
        for month in Set(checked.flatMap(\.months.keys)) where month <= today {
            let here = Set(extra.filter { $0.monthStart == month }).union(noted.filter { $0.monthStart == month }).count
            let most = checked.map { $0.months[month] ?? 0 }.max() ?? 0
            if most > here { add(month, meters: 0, count: most - here) }
        }
        guard !years.isEmpty else { return nil }

        let unit = usesMiles ? 1609.344 : 1000
        let this = Goal.week(of: today, calendar: calendar)[0], first = this.adding(-7 * (GoalSummary.weeksShown - 1))
        let recent = moves.filter { $0.day >= first }, hasDistance = recent.contains { $0.meters > 0 }
        let values: [(CalendarDay, Double)] = hasDistance ? recent.map { ($0.day, $0.meters / unit) }
            : recent.map { ($0.day, 1) } + extra.filter { $0 >= first }.map { ($0, 1) }
        let byWeek = Dictionary(grouping: values) { Goal.week(of: $0.0, calendar: calendar)[0] }.mapValues { $0.reduce(0) { $0 + $1.1 } }
        let weeks: [GoalSummary.Week] = byWeek.isEmpty ? [] : (0..<GoalSummary.weeksShown).map { week in
            let start = first.adding(7 * week)
            return GoalSummary.Week(start: start, value: byWeek[start] ?? 0)
        }

        let all = years.values.reduce((meters: 0.0, count: 0)) { ($0.meters + $1.meters, $0.count + $1.count) }
        let times = times(source, all.count), now = years[today.year]
        let title: String, detail: String
        if all.meters > 0 {
            title = GoalSummary.distance(all.meters, usesMiles: usesMiles)
            detail = [now.flatMap { $0.meters > 0 ? "\(GoalSummary.amount($0.meters / unit)) this year" : nil }, "\(times) in all"]
                .compactMap(\.self).joined(separator: " · ")
        } else {
            title = times
            detail = now.map { "\($0.count) this year" } ?? "Last one in \(String(years.keys.max() ?? today.year))"
        }
        return MoveSummary(source: source, years: years.values.sorted { $0.year > $1.year }, weeks: weeks, title: title, detail: detail)
    }

    static func times(_ source: GoalSource, _ count: Int) -> String {
        source == .walk ? GoalSummary.count(count, "walk", "walks") : GoalSummary.count(count, "run", "runs")
    }
}
