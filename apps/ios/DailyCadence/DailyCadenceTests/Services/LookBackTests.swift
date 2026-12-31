import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct LookBackTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private var today: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 30))! }
    private func day(_ offset: Int, hour: Int = 0) -> Date { calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: offset, to: today)!)! }

    private func note(_ type: NoteType, _ offset: Int, _ title: String = "", details: NoteDetails? = nil, stat: String? = nil) -> LookBackNote {
        LookBackNote(occurredAt: day(offset, hour: 9), type: type, title: title, details: details, stat: stat)
    }

    @Test(arguments: [("7h 20m", 440), ("8h", 480), ("45m", 45), ("", nil), ("a lot", nil), ("30h", nil)] as [(String, Int?)])
    func readsOlderSleepNotes(_ text: String, _ minutes: Int?) {
        #expect(note(.sleep, 0, stat: text).sleepMinutes == minutes)
    }

    @Test func aRecordedNightWinsOverTheNote() {
        let notes = [note(.sleep, 0, details: NoteDetails(sleepMinutes: 480)), note(.sleep, -1, details: NoteDetails(sleepMinutes: 420))]
        #expect(LookBack.sleep(notes, recorded: [day(0): 7.5], calendar: calendar) == [day(0): 7.5, day(-1): 7])
    }

    @Test func comparesThirtyDaysWithTheThirtyBefore() {
        var days: LookBack.Days = [:]
        for offset in 0..<30 { days[day(-offset)] = 8 }
        for offset in 30..<60 { days[day(-offset)] = 7 }
        #expect(LookBack.compare(days, isCount: false, today: today, calendar: calendar) == .init(now: 8, before: 7))
        #expect(LookBack.compare(days.filter { $0.key > day(-32) }, isCount: false, today: today, calendar: calendar)?.before == nil)
        #expect(LookBack.compare([:], isCount: false, today: today, calendar: calendar) == nil)
        #expect(LookBack.compare([day(0): 2, day(-29): 1, day(-30): 4], isCount: true, today: today, calendar: calendar) == .init(now: 3, before: 4))
    }

    @Test func findsHistoryWithNothingLately() {
        func latest(_ days: LookBack.Days, includesToday: Bool = true) -> (day: Date, span: LookBack.Span)? {
            LookBack.latest(days, includesToday: includesToday, today: today, calendar: calendar)
        }
        let spring: LookBack.Days = [day(-240): 1, day(-250): 1]
        #expect(LookBack.compare(spring, isCount: true, today: today, calendar: calendar) == nil)
        #expect(latest(spring)?.day == day(-240) && latest(spring)?.span == .year)
        #expect(latest([day(-45): 7])?.span == .threeMonths)
        #expect(latest([day(-500): 7]) == nil, "Older than the longest chart")
        #expect(latest([day(0): 200], includesToday: false) == nil)
    }

    @Test func leavesOutADayThatIsNotOver() {
        let steps: LookBack.Days = [day(0): 200, day(-1): 8000, day(-2): 6000]
        #expect(LookBack.compare(steps, isCount: false, includesToday: false, today: today, calendar: calendar)?.now == 7000)
    }

    @Test func namesTheMood() {
        #expect(LookBack.moodTitle([4, 4, 2]) == "Mostly good")
        #expect(LookBack.moodTitle([5]) == "Great")
        #expect(LookBack.moodTitle([1, 3, 5, 2, 4]) == "Okay on average")
        #expect(LookBack.moodTitle([]) == nil)
    }

    @Test func onlyMentionsAClearPattern() {
        var moods: LookBack.Days = [:]
        for offset in 0..<20 { moods[day(-offset)] = offset % 2 == 0 ? 4 : 3 }
        let even = Set((0..<20).filter { $0 % 2 == 0 }.map { day(-$0) })
        let found = LookBack.pattern(moods: moods, candidates: [("Nothing", Set((0..<10).map { day(-$0) })), ("Even days", even)])
        #expect(found == .init(text: "Even days", with: 4, without: 3, daysWith: 10, daysWithout: 10))
        // A few good days could be luck.
        #expect(LookBack.pattern(moods: moods.filter { $0.key > day(-8) }, candidates: [("Even days", even)]) == nil)
    }

    @Test func countsEachBookOnce() {
        let done = NoteDetails(bookStatus: .finished), reading = NoteDetails(bookStatus: .reading)
        let notes = [note(.book, -1, "Circe", details: done), note(.book, -9, "circe ", details: done), note(.book, -20, "Circe", details: reading),
                     note(.book, -3, "Emma", details: reading), note(.book, -400, "Pachinko", details: done)]
        #expect(LookBack.finished(notes, in: day(-300)..<day(1)).map(\.title) == ["Circe"])
        #expect(LookBack.reading(notes, since: day(-90)).map(\.title) == ["Emma"])
    }

    @Test func groupsIntoWeeksAndMonths() {
        let days: LookBack.Days = [day(0): 1, day(-1): 3, day(-40): 5, day(-500): 9]
        #expect(LookBack.bars(days, span: .month, isCount: false, today: today, calendar: calendar).map(\.value) == [3, 1])
        #expect(LookBack.bars(days, span: .year, isCount: false, today: today, calendar: calendar).map(\.value) == [5, 2])
        #expect(LookBack.bars(days, span: .year, isCount: true, today: today, calendar: calendar).map(\.value) == [5, 4])
    }

    private func set(_ offset: Int, _ kg: Double) -> WorkoutSetSample {
        WorkoutSetSample(noteId: UUID(), occurredAt: day(offset, hour: 8), entryIndex: 0, setIndex: 0, reps: 5, weightKg: kg, durationSeconds: nil, distanceMeters: nil)
    }

    @Test func aLightDayDoesNotLookLikeAStepBack() throws {
        let strength = try #require(LookBack.strength([set(-500, 40), set(-200, 60), set(-10, 80), set(-3, 50)], today: today, calendar: calendar))
        #expect(strength.first.value == 60 && strength.latest.value == 80 && strength.gain == 20)
        #expect(LookBack.strength([set(-500, 40)], today: today, calendar: calendar) == nil)
    }

    @Test func tellsWhichMonth() {
        #expect(LookBack.since(day(-60), today: today, calendar: calendar) == "October")
        #expect(LookBack.since(day(-355), today: today, calendar: calendar) == "last January")
    }

    @Test func saysHowItCompares() {
        #expect(ProgressTopic.sleep.change(.init(now: 7.5, before: 7)) == "30m more than before")
        #expect(ProgressTopic.sleep.change(.init(now: 7.05, before: 7)) == "About the same as before")
        #expect(ProgressTopic.steps.change(.init(now: 6000, before: 8000)) == "2,000 fewer than before")
        #expect(ProgressTopic.workouts.change(.init(now: 12, before: 9)) == "3 more than the month before")
        #expect(ProgressTopic.workouts.change(.init(now: 9, before: 9)) == "Same as the month before")
        #expect(ProgressTopic.mood.change(.init(now: 4, before: nil)) == "Last 30 days")
    }

    @Test func plannedDaysAreNotPartOfTheLastMonth() {
        let today = Calendar.current.startOfDay(for: .now)
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }
        let days: LookBack.Days = [day(-30): 1, day(-29): 4, day(-1): 2, today: 2, day(1): 5, day(2): 5, day(3): 5]
        #expect(LookBack.recent(days, today: .now).sorted() == [2, 2, 4])
    }
}
