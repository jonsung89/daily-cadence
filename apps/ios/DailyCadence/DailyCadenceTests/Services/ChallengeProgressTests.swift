import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct ChallengeProgressTests {
    @Test func bothOnesInTheMorningBelongToYesterday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let challenge = Challenge(name: "Late", length: 365, tasks: [], dayEndsAt: 120)
        let fall = CalendarDay("2027-11-07")!, spring = CalendarDay("2027-03-14")!
        func day(_ date: CalendarDay, _ minutes: Int) -> CalendarDay {
            let time = date.date(calendar: calendar).addingTimeInterval(Double(minutes) * 60)
            return challenge.day(at: time, calendar: calendar)
        }
        #expect(day(fall, 90) == fall.adding(-1, calendar: calendar))
        #expect(day(fall, 150) == fall.adding(-1, calendar: calendar))
        #expect(day(fall, 180) == fall)
        #expect(day(spring, 119) == spring.adding(-1, calendar: calendar))
        #expect(day(spring, 120) == spring)
    }

    @Test func addingRemovingAndRestoringATaskKeepsTheDaysItWasThere() throws {
        let first = CalendarDay("2027-01-01")!
        var date = first.date()
        let store = ChallengeStore(now: { date })
        let water = ChallengeTask(kind: .water, name: "Water", amount: 1, unit: .gallons)
        let read = ChallengeTask(kind: .read, name: "Read")
        var item = Challenge(name: "January", length: 30, tasks: [water], startsOn: first)
        store.save(item)
        store.markAllDone(challenge: item.id, on: first)

        date = first.adding(1).date()
        item.tasks.append(read)
        store.save(item)
        store.markAllDone(challenge: item.id, on: first.adding(1))
        date = first.adding(2).date()
        item.tasks = [read]
        store.save(item)
        #expect(store.progress(item).streak == 2 && store.missedDay(item) == nil)
        item.tasks.append(water)
        store.save(item)
        let restored = try #require(store.challenge(item.id))
        #expect(restored.removedTasks.isEmpty && restored.tasks.last == water)
        item.tasks = [read]
        store.save(item)
        store.markAllDone(challenge: item.id, on: first.adding(2))

        date = first.adding(3).date()
        item.tasks.append(water)
        store.save(item)
        let current = try #require(store.challenge(item.id))
        #expect(current.tasks(on: first).map(\.id) == [water.id])
        #expect(current.tasks(on: first.adding(2)).map(\.id) == [read.id])
        #expect(current.tasks.last?.addedOn == first.adding(3))
        #expect(store.progress(current).streak == 3 && store.missedDay(current) == nil)
        store.startOver(item.id)
        let restarted = try #require(store.challenge(item.id))
        #expect(restarted.removedTasks.isEmpty && restarted.tasks.allSatisfy { $0.addedOn == nil })
        #expect(restarted.tasks(on: first).map(\.id) == [water.id])
        #expect(restarted.tasks(on: first.adding(2)).map(\.id) == [read.id])
        for offset in 0...2 {
            #expect(store.day(item.id, on: first.adding(offset)).isComplete(for: restarted))
        }
    }

    @Test func streaksSurviveTaskEditsAndStayWithTheirTry() throws {
        let first = CalendarDay("2027-01-01")!
        var date = first.adding(1).date().addingTimeInterval(12 * 3600)
        let store = ChallengeStore(now: { date })
        let task = ChallengeTask(kind: .water, name: "Water", amount: 1, unit: .gallons)
        var item = Challenge(name: "January", length: 30, tasks: [task], startsOn: first)
        store.save(item)
        for offset in 0...1 { store.markAllDone(challenge: item.id, on: first.adding(offset)) }
        date = first.adding(2).date().addingTimeInterval(12 * 3600)
        item.tasks.append(.init(kind: .workout, name: "Move"))
        store.save(item)
        #expect(store.progress(item).streak == 2)
        #expect(store.progress(item).daysToGo == 28)
        date = first.adding(4).date().addingTimeInterval(12 * 3600)
        #expect(store.progress(item).bestToShow == 2)
        #expect(store.missedDay(item) == first.adding(3))
        store.keepGoing(item.id)
        let kept = try #require(store.challenge(item.id))
        #expect(kept.keptGoing == [first.adding(2), first.adding(3)])
        #expect(store.missedDay(kept) == nil)
        store.markAllDone(challenge: item.id, on: first.adding(4))
        #expect(store.progress(kept).streak == 1)
        #expect(store.totals(kept).lines.map(\.value) == ["1", "3"])
        store.startOver(item.id)
        let new = try #require(store.challenge(item.id))
        #expect(new.earlierTries == [.init(start: first, end: first.adding(3), tasks: kept.tasks)] && new.keptGoing.isEmpty)
        #expect(store.progress(new).daysDone == 1 && store.allDays(new.id).count == 3)
        #expect(store.totals(new).lines.map(\.value) == ["1", "1"])
    }
}
