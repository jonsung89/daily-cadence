import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct GoalLineTests {
    private func day(_ text: String) -> CalendarDay { CalendarDay(text)! }
    private func at(_ text: String) -> Date { day(text).date().addingTimeInterval(9 * 3600) }
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        return calendar
    }()

    private func goal(_ preset: String, from start: String = "2027-01-01") -> Goal {
        var goal = GoalPreset.find(preset)!.makeGoal(now: at(start))
        goal.startsOn = nil
        return goal
    }

    private func input(_ goal: Goal, _ days: [String] = [], today: String, notes: [LookBackNote] = []) -> GoalSummary.Input {
        .init(goal: goal, days: Set(days.map(day)), notes: notes, today: day(today), usesMiles: true, calendar: calendar)
    }

    private func run(_ on: String, miles: Double) -> LookBackNote {
        LookBackNote(occurredAt: at(on), type: .activity, title: "", distances: ["run": miles * 1609.344])
    }

    // MARK: Which line

    @Test(arguments: [
        ("2026-12-25", "US", nil), ("2026-12-26", "US", "Got a goal in mind for 2027?"), ("2027-01-10", "US", "Got a goal in mind for 2027?"),
        ("2027-01-11", "US", "It's not too late for a resolution"), ("2027-01-21", "US", "Still thinking about a resolution?"),
        ("2027-02-10", "US", "Still thinking about a resolution?"), ("2027-02-11", "US", nil),
        ("2027-04-10", "US", "Got a goal for this spring?"), ("2027-06-25", "US", "Got a goal for this summer?"),
        ("2027-10-01", "US", "Got a goal for this fall?"), ("2027-10-01", "GB", "Got a goal for this autumn?"),
        ("2027-04-10", "AU", "Got a goal for this autumn?"), ("2027-10-01", "AU", "Got a goal for this spring?"),
        ("2027-06-25", "AU", nil), ("2027-04-10", "SG", nil), ("2027-04-10", nil, nil), ("2027-01-11", nil, "It's not too late for a resolution"),
    ] as [(String, String?, String?)])
    func someoneWithoutAGoalSeesOneLineAtATime(_ on: String, _ region: String?, _ text: String?) {
        #expect(GoalLine.start(on: day(on), region: region, words: .bundled)?.text == text)
    }

    @Test func aLinePutAwayStaysAwayForThatYearOnly() throws {
        let december = try #require(GoalLine.start(on: day("2026-12-28"), region: "US", words: .bundled))
        let january = try #require(GoalLine.start(on: day("2027-01-05"), region: "US", words: .bundled))
        let later = try #require(GoalLine.start(on: day("2027-01-12"), region: "US", words: .bundled))
        let next = try #require(GoalLine.start(on: day("2027-12-28"), region: "US", words: .bundled))
        let seen = GoalLinesSeen.adding(december, to: "")
        #expect(GoalLinesSeen.contains(january, in: seen))
        #expect(!GoalLinesSeen.contains(later, in: seen) && !GoalLinesSeen.contains(next, in: seen))
    }

    @Test func onlyTheNewYearGoalDoneMostGetsALine() {
        let read = goal("read"), run = goal("run", from: "2026-12-20"), walk = goal("walk", from: "2026-10-01")
        var paused = goal("cook")
        paused.pausedAt = .now
        let done = [read.id: 5, run.id: 9, walk.id: 40, paused.id: 50]
        #expect(GoalLine.newYearGoal([read, run, walk, paused], year: 2027) { done[$0.id] ?? 0 }?.id == run.id)
        #expect(GoalLine.newYearGoal([walk, paused], year: 2027) { done[$0.id] ?? 0 } == nil)
    }

    @Test func lateJanuarySaysHowItWentOrAsks() {
        let read = goal("read")
        #expect(GoalLine.january(read, done: 11, today: day("2027-01-30"), words: .bundled)?.text == "You read on 11 days this month")
        #expect(GoalLine.january(read, done: 11, today: day("2027-02-03"), words: .bundled)?.text == "You read on 11 days in January")
        let quiet = GoalLine.january(read, done: 3, today: day("2027-01-30"), words: .bundled)
        #expect(quiet?.text == "How's the reading going?" && quiet?.kind == .january(read, isQuiet: true))
        #expect(GoalLine.january(read, done: 11, today: day("2027-01-24"), words: .bundled) == nil)
        #expect(GoalLine.january(read, done: 11, today: day("2027-02-06"), words: .bundled) == nil)
        // Begun on the 14th, there were half as many days to do it on.
        #expect(GoalLine.january(goal("read", from: "2027-01-14"), done: 6, today: day("2027-01-30"), words: .bundled)?.text == "You read on 6 days this month")
    }

    @Test func aRenamedGoalKeepsItsOwnName() {
        var goal = goal("read")
        goal.name = "Finish {days} of Korean"
        #expect(GoalLine.january(goal, done: 11, today: day("2027-01-30"), words: .bundled)?.text == "Finish {days} of Korean: 11 days this month")
    }

    // MARK: Runs

    @Test func earlyMarchAddsUpTheMiles() throws {
        let miles = ["2027-01-05": 6.0, "2027-01-12": 4, "2027-01-19": 5, "2027-01-26": 2, "2027-02-02": 8, "2027-02-09": 6, "2027-02-16": 7, "2027-02-23": 9, "2027-03-01": 3]
        let notes = miles.map { run($0.key, miles: $0.value) } + [run("2026-12-20", miles: 5)]
        let summary = GoalSummary.year(input(goal("run"), Array(miles.keys), today: "2027-03-02", notes: notes))
        #expect(summary.title == "50 miles this year" && summary.line == "You've run 50 miles this year")
        #expect(summary.detail == "9 runs. Miles each week:")
        #expect(summary.fact == "Last week was your longest yet, 9 miles.")
        guard case .weeks(let weeks) = summary.chart else { Issue.record("Should be bars"); return }
        #expect(weeks.map { $0.value.rounded() } == [6, 4, 5, 2, 8, 6, 7, 9, 3])
        #expect(GoalLine.march(goal("run"), summary, done: 9, today: day("2027-03-02"))?.id == "2027 march")
        #expect(GoalLine.march(goal("run"), summary, done: 9, today: day("2027-03-11")) == nil)
        #expect(GoalLine.march(goal("run"), summary, done: 4, today: day("2027-03-02")) == nil)
    }

    @Test func runsWithoutADistanceAreCountedInstead() {
        let days = ["2027-01-05", "2027-01-12", "2027-01-19"]
        // One checked off by hand, and one logged without how far.
        let byHand = input(goal("run"), days, today: "2027-03-02", notes: days.dropLast().map { run($0, miles: 3) })
        #expect(GoalSummary.year(byHand).line == "You've gone on 3 runs this year")
        #expect(GoalSummary.year(input(goal("run"), days, today: "2027-03-02", notes: days.map { run($0, miles: $0 == days[0] ? 0 : 3) })).line == "You've gone on 3 runs this year")
        if case .month = GoalSummary.progress(byHand).chart {} else { Issue.record("Should be the month") }
    }

    @Test func aLongerWeekEarlierMeansNothingIsSaid() {
        let notes = [run("2027-01-05", miles: 12), run("2027-02-16", miles: 7), run("2027-02-23", miles: 9), run("2027-03-01", miles: 3)]
        #expect(GoalSummary.distance(input(goal("run"), today: "2027-03-02", notes: notes))?.fact == nil)
    }

    @Test func distanceComesFromTheWatchOrWhatWasTyped() throws {
        func note(_ type: NoteType, _ title: String, health: Double? = nil, _ entries: [WorkoutEntry] = []) -> MockNote {
            var note = MockNote(id: UUID(), occurredAt: .now, type: type, content: .text(title: title, body: []), workoutEntries: entries)
            if let health { note.details = NoteDetails(health: HealthSummary(sessionId: "a", source: "Apple Watch", distanceMeters: health)) }
            return note
        }
        let treadmill = WorkoutEntry(name: "Treadmill", sets: [WorkoutSet(id: UUID(), distanceMeters: 1500)])
        let squat = WorkoutEntry(exerciseId: UUID(), name: "Squat", sets: [WorkoutSet(id: UUID(), reps: 5, weightKg: 100)])
        // Both were there: the same run once, not twice.
        #expect(GoalSource.distances(note(.workout, "Morning run", health: 5000, [WorkoutEntry(name: "Run", sets: [WorkoutSet(id: UUID(), distanceMeters: 4800)])])) == [.run: 5000])
        #expect(GoalSource.distances(note(.activity, "Morning run")) == [.run: 0])
        #expect(GoalSource.distances(note(.workout, "Leg day", health: 2600, [squat, treadmill])) == [.run: 1500])
        #expect(GoalSource.distances(note(.workout, "Leg day", [squat])).isEmpty)
        let both = [("Run", 5000.0), ("Walk", 2000.0)].map { WorkoutEntry(name: $0.0, sets: [WorkoutSet(id: UUID(), distanceMeters: $0.1)]) }
        #expect(GoalSource.distances(note(.workout, "Run and walk", health: 7000, both)) == [.run: 5000, .walk: 2000])
        #expect(LookBackNote(move: note(.workout, "Leg day", [squat]))?.lifts == [squat.exerciseId!])
        #expect(LookBackNote(move: note(.activity, "Swim", health: 900)) == nil)
    }

    // MARK: Months

    @Test func aMonthShowsItsDaysAndOneGoodThing() {
        let days = ["2027-01-02", "2027-01-03", "2027-01-05", "2027-01-13", "2027-01-19", "2027-01-26"]
        let summary = GoalSummary.month(input(goal("read"), days, today: "2027-01-30"))
        #expect(summary.title == "6 days of reading in January" && summary.fact == "You read every week this month.")
        // A week without: nothing to say, and nothing is said about it.
        #expect(GoalSummary.month(input(goal("read"), Array(days.dropLast()), today: "2027-01-30")).fact == nil)
        #expect(GoalSummary.month(input(goal("read"), ["2027-01-04"], today: "2027-01-05")).title == "1 day of reading in January")
        #expect(GoalSummary.month(input(goal("read"), ["2027-01-04", "2027-02-02", "2027-02-04"], today: "2027-02-12")).fact == "1 more than last month.")
    }

    @Test func aNewMonthStartsWithTheOneBefore() {
        let january: Set = [day("2027-01-20")]
        #expect(GoalSummary.shownMonth(days: january, today: day("2027-02-03")) == day("2027-01-01"))
        #expect(GoalSummary.shownMonth(days: january, today: day("2027-02-08")) == day("2027-02-01"))
        #expect(GoalSummary.shownMonth(days: january.union([day("2027-02-01")]), today: day("2027-02-03")) == day("2027-02-01"))
    }

    // MARK: Other goals

    @Test func booksSleepAndStrengthHaveTheirOwnCharts() {
        func book(_ title: String, _ on: String) -> LookBackNote {
            LookBackNote(occurredAt: at(on), type: .book, title: title, details: NoteDetails(bookStatus: .finished))
        }
        let books = [book("Circe", "2027-01-10"), book("Emma", "2027-02-10"), book("Pachinko", "2026-02-01"), book("Later", "2026-08-01")]
        let shelf = GoalSummary.progress(input(goal("read"), today: "2027-03-02", notes: books))
        #expect(shelf.title == "2 books this year" && shelf.fact == "One more than this time last year.")

        var sleep = input(goal("sleep"), today: "2027-03-02")
        for offset in 0..<60 { sleep.nights[day("2027-03-02").adding(-offset).date()] = offset < 30 ? 7.25 : 6 + 2.0 / 3 }
        #expect(GoalSummary.progress(sleep).title == "35 minutes more a night")
        #expect(GoalSummary.progress(sleep).fact == "That's about 18 more hours of sleep in the last 30 days.")
        for offset in 0..<30 { sleep.nights[day("2027-03-02").adding(-offset).date()] = 6 }
        #expect(GoalSummary.progress(sleep).title == "6h a night" && GoalSummary.progress(sleep).fact == nil)

        var strong = input(goal("strong"), today: "2027-03-02")
        func point(_ on: String, _ value: Double) -> ExerciseProgressModel.DayPoint { .init(day: day(on).date(), value: value, reps: 5) }
        let first = point("2027-01-04", 95), last = point("2027-03-01", 115)
        strong.amount = { value, _ in "\(Int(value)) lb" }
        strong.lift = ("Squat", LookBack.Strength(metric: .topSet, latest: last, first: first, best: last, points: [first, last]))
        #expect(GoalSummary.progress(strong).title == "Squat is up 20 lb" && GoalSummary.progress(strong).fact == "115 lb is your best so far.")
    }

    @Test func cookingShowsPhotosOnceThereAreAFew() {
        let days = ["2027-01-04", "2027-01-08", "2027-02-02", "2027-02-04", "2027-02-06", "2027-02-08"]
        var cook = input(goal("cook"), days, today: "2027-02-12")
        #expect(GoalSummary.progress(cook).title == "4 days of cooking in February")
        cook.photos = (0..<3).map { _ in .init(id: UUID(), title: "Soup", media: MediaPayload(kind: .image, aspectRatio: 1)) }
        #expect(GoalSummary.progress(cook).title == "4 meals this month" && GoalSummary.progress(cook).fact == "Twice as many as last month.")
    }

    @Test func theMostLoggedLiftIsShown() {
        let squat = UUID(), bench = UUID()
        func lift(_ on: String, _ ids: UUID...) -> LookBackNote { LookBackNote(occurredAt: at(on), type: .workout, title: "", lifts: ids) }
        #expect(GoalSummary.mostLogged([lift("2027-01-01", squat), lift("2027-01-03", squat, bench), lift("2027-01-05", bench), lift("2027-01-06", squat)]) == squat)
        #expect(GoalSummary.mostLogged([]) == nil)
    }

    // MARK: Wording

    @Test func everyReadyMadeGoalHasItsWords() {
        let words = GoalWords.bundled
        for id in GoalPreset.all.map(\.id) + ["own"] {
            #expect(Set(words.goals[id]?.keys.map { $0 } ?? []) == ["month", "quiet", "title", "everyWeek", "year"], "\(id)")
        }
        for text in words.lines.values + words.goals.values.flatMap(\.values) {
            #expect(!text.contains("—") && text.count <= GoalWords.maxLength && !text.isEmpty)
        }
    }

    @Test func theServerCanOnlyChangeLinesThatWork() {
        let words = GoalWords.bundled.replacing(with: GoalWords(
            lines: ["spring": "Any plans for spring?", "summer": " ", "fall": "Hi {name}", "newYear": "Ready for {year", "new": "Unknown"],
            goals: ["read": ["quiet": "Reading anything good?"], "nope": ["quiet": "Unknown"]]
        ))
        #expect(words.line("spring") == "Any plans for spring?")
        #expect(words.line("summer") == GoalWords.bundled.line("summer") && words.line("fall") == GoalWords.bundled.line("fall"))
        #expect(words.lines["newYear"] == GoalWords.bundled.lines["newYear"] && words.lines["new"] == nil && words.goals["nope"] == nil)
        #expect(words.goal(goal("read"), "quiet") == "Reading anything good?")
        #expect(words.goals["read"]?["title"] == GoalWords.bundled.goals["read"]?["title"])
    }

    @Test func wordingIsAskedForOnceADayAndKept() async throws {
        let name = "GoalLineTests.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var asked = 0, answer: GoalWords? = GoalWords(lines: ["spring": "Any plans for spring?"], goals: [:]), isOffline = true
        let fetch: () async throws -> GoalWords? = {
            asked += 1
            if isOffline { throw URLError(.notConnectedToInternet) }
            return answer
        }
        let store = GoalWordsStore(defaults: defaults, fetch: fetch), now = Date.now
        await store.refresh(now: now)
        #expect(store.words == .bundled)
        isOffline = false
        await store.refresh(now: now)
        await store.refresh(now: now.addingTimeInterval(3600))
        #expect(asked == 2 && store.words.line("spring") == "Any plans for spring?")
        #expect(GoalWordsStore(defaults: defaults, fetch: fetch).words == store.words)
        answer = nil
        await store.refresh(now: now.addingTimeInterval(25 * 3600))
        #expect(store.words == .bundled && GoalWordsStore(defaults: defaults, fetch: fetch).words == .bundled)
    }
}
