import Foundation

/// How a goal is going in one picture: a title, the chart that suits that
/// kind of goal, and one good thing that's true, if there is one. Never says
/// that someone is behind.
struct GoalSummary: Equatable {
    enum Chart: Equatable {
        /// A month with the days it was done.
        case month(CalendarDay, done: Set<CalendarDay>)
        /// Something added up by week.
        case weeks([Week])
        case books([LookBack.Book])
        /// Hours a night, over the last 30 days and the 30 before.
        case nights(before: Double, now: Double)
        case strength(LookBack.Strength)
        case photos([Photo])
    }

    struct Week: Equatable, Identifiable {
        var id: CalendarDay { start }
        let start: CalendarDay
        let value: Double
    }

    /// A note's first photo.
    struct Photo: Equatable, Identifiable {
        let id: UUID
        let title: String
        let media: MediaPayload
    }

    var title: String
    var detail: String?
    var chart: Chart
    var fact: String?
    /// The same as a sentence, for the line on Today.
    var line: String?

    static let weeksShown = 9

    /// Everything a summary can use, so it can be tested without any stores.
    struct Input {
        var goal: Goal
        /// Every day it was done that's on the phone.
        var days: Set<CalendarDay>
        /// All of this year's, when some of its months aren't on the phone.
        var yearTotal = 0
        var notes: [LookBackNote] = []
        var nights: LookBack.Days = [:]
        var lift: (name: String, strength: LookBack.Strength)?
        /// Of the notes that counted this month.
        var photos: [Photo] = []
        var today: CalendarDay
        var words = GoalWords.bundled
        var usesMiles = Locale.current.measurementSystem == .us
        var calendar = Calendar.current
        /// "155 lb"
        var amount: (Double, ExerciseProgressModel.Metric) -> String = StrengthCard.amount
    }

    // MARK: - Which one

    /// The chart for this kind of goal. Without enough to draw it, the month.
    static func progress(_ input: Input) -> GoalSummary {
        let counts = input.goal.counts
        if !counts.isEmpty {
            if counts.isSubset(of: [.run, .walk]), let summary = distance(input) { return summary }
            if counts == [.book], let summary = books(input) { return summary }
            if counts == [.sleep], let summary = sleep(input) { return summary }
            if counts == [.strength], let summary = strength(input) { return summary }
        }
        if showsPhotos(input.goal), let summary = photos(input) { return summary }
        return month(input)
    }

    /// Goals whose photos say more than dots would.
    static func showsPhotos(_ goal: Goal) -> Bool {
        (!goal.counts.isEmpty && goal.counts.isSubset(of: [.recipe, .meal, .media])) || goal.preset == "art"
    }

    // MARK: - A month

    /// This month, or the one before in the first days of a new one, while
    /// this one is still empty.
    static func shownMonth(days: Set<CalendarDay>, today: CalendarDay) -> CalendarDay {
        let this = today.monthStart, last = this.adding(-1).monthStart
        func has(_ month: CalendarDay) -> Bool { days.contains { $0.monthStart == month } }
        return today.day <= 7 && !has(this) && has(last) ? last : this
    }

    static func month(_ input: Input, of month: CalendarDay? = nil) -> GoalSummary {
        let month = month ?? shownMonth(days: input.days, today: input.today)
        let done = input.days.filter { $0.monthStart == month }
        let title = done.isEmpty ? input.goal.name : input.words.goal(input.goal, "title", [
            "days": count(done.count, "day", "days"), "month": name(ofMonth: month),
        ])
        return GoalSummary(title: title, chart: .month(month, done: done), fact: monthFact(input, month, done.count))
    }

    private static func monthFact(_ input: Input, _ month: CalendarDay, _ done: Int) -> String? {
        let isOver = month != input.today.monthStart
        let end = isOver ? month.adding(32).monthStart.adding(-1) : input.today
        // Whole weeks, also the days of one that fall in the month before.
        var weeks: [[CalendarDay]] = [], day = month
        while day <= end {
            let week = Goal.week(of: day, calendar: input.calendar)
            weeks.append(week)
            day = week[6].adding(1)
        }
        if !isOver, weeks.count >= 3, weeks.allSatisfy({ !input.days.isDisjoint(with: $0) }) { return input.words.goal(input.goal, "everyWeek") }
        let last = month.adding(-1).monthStart, before = input.days.filter { $0.monthStart == last }.count
        guard !isOver, before > 0, done > before else { return nil }
        return input.words.line("moreDays", ["count": String(done - before)])
    }

    // MARK: - Runs and walks

    private struct Move {
        let day: CalendarDay
        let meters: Double
    }

    private static func moves(_ input: Input) -> [Move] {
        input.notes.compactMap { note in
            let meters = input.goal.counts.compactMap { note.distances?[$0.rawValue] }.max()
            let day = CalendarDay(note.occurredAt)
            return meters.flatMap { day <= input.today ? Move(day: day, meters: $0) : nil }
        }
    }

    /// Distance by week. Only when every time has one, or the number would be
    /// less than they really did.
    static func distance(_ input: Input) -> GoalSummary? {
        let moves = moves(input), year = moves.filter { $0.day.year == input.today.year }
        let days = input.days.filter { $0.year == input.today.year && $0 <= input.today }
        guard !year.isEmpty, year.allSatisfy({ $0.meters > 0 }), days.isSubset(of: year.map(\.day)) else { return nil }
        let total = year.reduce(0) { $0 + $1.meters }, text = distance(total, input)
        let unit = input.goal.counts == [.walk] ? ("walk", "walks") : input.goal.counts == [.run] ? ("run", "runs") : ("time", "times")
        let word = input.goal.counts == [.walk] ? "distanceWalk" : input.goal.counts == [.run] ? "distanceRun" : "distanceBoth"
        let weeks = weeks(moves.map { ($0.day, input.usesMiles ? $0.meters / 1609.344 : $0.meters / 1000) }, input)
        return GoalSummary(
            title: "\(text) this year",
            detail: "\(count(year.count, unit.0, unit.1)). \(input.usesMiles ? "Miles" : "Kilometers") each week:",
            chart: .weeks(weeks),
            fact: longest(moves, input),
            line: input.words.line(word, ["distance": text])
        )
    }

    /// Whether last week or this one beats every week before it.
    private static func longest(_ moves: [Move], _ input: Input) -> String? {
        let byWeek = Dictionary(grouping: moves) { Goal.week(of: $0.day, calendar: input.calendar)[0] }.mapValues { $0.reduce(0) { $0 + $1.meters } }
        guard byWeek.count >= 3 else { return nil }
        let this = Goal.week(of: input.today, calendar: input.calendar)[0], last = this.adding(-7)
        // Weeks that look the same shouldn't be told apart.
        func beats(_ week: CalendarDay) -> Double? {
            guard let meters = byWeek[week], byWeek.allSatisfy({ $0.key == week || distance($0.value, input) != distance(meters, input) && $0.value < meters }) else { return nil }
            return meters
        }
        if let meters = beats(this) { return input.words.line("longestThisWeek", ["distance": distance(meters, input)]) }
        return beats(last).map { input.words.line("longestLastWeek", ["distance": distance($0, input)]) }
    }

    /// "50 miles", or "3.2 miles" for a short one.
    static func distance(_ meters: Double, usesMiles: Bool) -> String {
        let text = amount(meters / (usesMiles ? 1609.344 : 1000))
        return "\(text) \(usesMiles ? (text == "1" ? "mile" : "miles") : "km")"
    }

    private static func distance(_ meters: Double, _ input: Input) -> String { distance(meters, usesMiles: input.usesMiles) }

    static func amount(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(value < 9.95 ? 0...1 : 0...0))) }

    /// The last weeks of this year, empty ones included.
    private static func weeks(_ values: [(day: CalendarDay, value: Double)], _ input: Input) -> [Week] {
        let byWeek = Dictionary(grouping: values.filter { $0.day.year == input.today.year }) { Goal.week(of: $0.day, calendar: input.calendar)[0] }
        let this = Goal.week(of: input.today, calendar: input.calendar)[0]
        let begins = CalendarDay("\(input.today.year)-01-01").map { Goal.week(of: $0, calendar: input.calendar)[0] } ?? this
        return (0..<weeksShown).reversed().map { this.adding(-7 * $0) }.filter { $0 >= begins }.map { start in
            Week(start: start, value: byWeek[start]?.reduce(0) { $0 + $1.value } ?? 0)
        }
    }

    // MARK: - The year so far

    /// Distance when it's known, or how many times by week.
    static func year(_ input: Input) -> GoalSummary {
        if !input.goal.counts.isEmpty, input.goal.counts.isSubset(of: [.run, .walk]), let summary = distance(input) { return summary }
        let days = input.days.filter { $0.year == input.today.year && $0 <= input.today }, total = max(days.count, input.yearTotal)
        let unit = input.goal.unit, times = count(total, unit.one, unit.many)
        return GoalSummary(
            title: "\(times) this year",
            detail: "\(unit.many.prefix(1).uppercased())\(unit.many.dropFirst()) each week:",
            chart: .weeks(weeks(days.map { ($0, 1) }, input)),
            line: input.words.goal(input.goal, "year", ["count": times, "days": count(total, "day", "days")])
        )
    }

    // MARK: - Books, sleep, strength and photos

    private static func books(_ input: Input) -> GoalSummary? {
        let calendar = CalendarDay.gregorian, today = input.today.date()
        guard let start = CalendarDay("\(input.today.year)-01-01")?.date(), let lastStart = CalendarDay("\(input.today.year - 1)-01-01")?.date(),
              let lastYear = calendar.date(byAdding: .year, value: -1, to: today) else { return nil }
        // Through the end of the day, this year and last.
        let read = LookBack.finished(input.notes, in: start..<input.today.adding(1).date())
        guard !read.isEmpty else { return nil }
        let before = LookBack.finished(input.notes, in: lastStart..<CalendarDay(lastYear).adding(1).date()).count, more = read.count - before
        return GoalSummary(
            title: "\(count(read.count, "book", "books")) this year", chart: .books(read),
            fact: before > 0 && more > 0 ? input.words.line(more == 1 ? "oneMoreBook" : "moreBooks", ["count": String(more)]) : nil
        )
    }

    private static func sleep(_ input: Input) -> GoalSummary? {
        guard let comparison = LookBack.compare(input.nights, isCount: false, today: input.today.date()), let before = comparison.before else { return nil }
        let more = Int(((comparison.now - before) * 60).rounded())
        let title = more >= 5 ? "\(count(more, "minute", "minutes")) more a night" : "\(NoteDetails.length(Int((comparison.now * 60).rounded()))) a night"
        let nights = LookBack.recent(input.nights, today: input.today.date()).count, hours = Int((Double(more * nights) / 60).rounded())
        return GoalSummary(
            title: title, chart: .nights(before: before, now: comparison.now),
            fact: more >= 5 && hours >= 2 ? input.words.line("moreSleep", ["hours": String(hours)]) : nil
        )
    }

    private static func strength(_ input: Input) -> GoalSummary? {
        guard let lift = input.lift, lift.strength.points.count > 1 else { return nil }
        let strength = lift.strength, isUp = strength.gain > strength.first.value * 0.01
        return GoalSummary(
            title: isUp ? "\(lift.name) is up \(input.amount(strength.gain, strength.metric))" : lift.name, chart: .strength(strength),
            fact: isUp && strength.latest.value >= strength.best.value ? input.words.line("bestLift", ["amount": input.amount(strength.best.value, strength.metric)]) : nil
        )
    }

    /// The exercise that shows up in the most workouts, the latest one first
    /// when it's a tie.
    static func mostLogged(_ notes: [LookBackNote]) -> UUID? {
        var count: [UUID: Int] = [:], latest: [UUID: Date] = [:]
        for note in notes {
            for lift in Set(note.lifts ?? []) {
                count[lift, default: 0] += 1
                latest[lift] = max(latest[lift] ?? .distantPast, note.occurredAt)
            }
        }
        return count.keys.max { (count[$0]!, latest[$0]!) < (count[$1]!, latest[$1]!) }
    }

    private static func photos(_ input: Input) -> GoalSummary? {
        let month = shownMonth(days: input.days, today: input.today), done = input.days.filter { $0.monthStart == month }.count
        guard input.photos.count >= 2 else { return nil }
        let unit = input.goal.unit, isOver = month != input.today.monthStart
        let before = input.days.filter { $0.monthStart == month.adding(-1).monthStart }.count
        let fact: String? = isOver || before == 0 || done <= before ? nil
            : done == before * 2 ? input.words.line("twice") : input.words.line("moreDays", ["count": String(done - before)])
        return GoalSummary(
            title: "\(count(done, unit.one, unit.many)) \(isOver ? "in \(name(ofMonth: month))" : "this month")",
            chart: .photos(input.photos), fact: fact
        )
    }

    // MARK: - Words

    static func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number.formatted()) \(number == 1 ? one : many)" }

    static func name(ofMonth month: CalendarDay) -> String { month.date().formatted(.dateTime.month(.wide)) }
}
