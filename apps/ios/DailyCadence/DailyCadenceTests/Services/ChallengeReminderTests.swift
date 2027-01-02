import Foundation
import Testing
import UserNotifications
@testable import DailyCadence

@MainActor
struct ChallengeReminderTests {
    @Test func todayHasACountLaterDaysHaveNumbersAndTapsCarryTheId() throws {
        let today = CalendarDay("2027-01-13")!
        let now = today.date().addingTimeInterval(12 * 3600)
        let preset = ChallengePreset.all[0]
        let challenge = preset.challenge(preset.levels[0], startsOn: today.adding(-12))
        let store = ChallengeStore(now: { now })
        store.save(challenge)
        for task in challenge.tasks.prefix(3) { store.setDone(true, task: task.id, challenge: challenge.id, on: today) }
        func plan() -> [ChallengeReminderScheduler.Planned] {
            ChallengeReminderScheduler.plan(store.challenges, now: now) { store.day($0, on: $1) }
        }
        let requests = plan()
        #expect(requests.count == 14)
        let first = try #require(requests.first)
        let request = ChallengeReminderScheduler.request(for: first)
        #expect(request.content.title == "75 Hard" && request.content.body == "3 left for day 13")
        #expect(request.content.userInfo["challengeId"] as? String == challenge.id.uuidString.lowercased())
        #expect(CalendarDay.gregorian.component(.hour, from: first.date) == 20)
        store.markAllDone(challenge: challenge.id, on: today)
        #expect(plan().first?.body == "Day 14")
        store.leave(challenge.id)
        #expect(plan().isEmpty)
    }

    @Test func remindersLeaveOtherRequestsAndInFlightPlansAlone() {
        let goals = (0..<28).map { "goal.\($0)" }
        let notes = (0..<32).map { "reminder.\($0)" }
        let old = (0..<14).map { "challenge.\($0)" }
        func slots(_ pending: [String], planned: [String] = []) -> Int {
            ChallengeReminderScheduler.availableSlots(pending: pending, planned: planned)
        }
        #expect(slots(old + notes) >= 14)
        #expect(slots(old + goals + notes) == 4)
        #expect(slots(old + notes, planned: goals + notes) == 4)
        #expect(slots(goals + notes + ["a", "b", "c", "d"]) == 0)
    }

    @Test func noPastRemindersAndNoneAfterTheLastDay() {
        let date = CalendarDay("2027-01-15")!
        let item = Challenge(name: "Walk", length: 1, tasks: [.init(kind: .walk, name: "Walk")],
                             startsOn: date, reminderMinutes: 60, dayEndsAt: 120)
        func plan(_ now: Date) -> [ChallengeReminderScheduler.Planned] {
            ChallengeReminderScheduler.plan([item], now: now) { ChallengeDay(challengeId: $0, day: $1) }
        }
        #expect(plan(date.date()).first?.date == date.adding(1).date().addingTimeInterval(3600))
        #expect(plan(date.adding(1).date().addingTimeInterval(3700)).isEmpty)
    }
}
