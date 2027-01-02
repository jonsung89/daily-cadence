import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct ChallengeJoinTests {
    @Test func startingSoftSavesItsEditedTasksAndOpensOnlyTheDay() throws {
        let preset = try #require(ChallengePreset.find("75"))
        let soft = try #require(preset.levels.first { $0.id == "soft" })
        let now = Date.now
        let store = ChallengeStore()
        var draft = ChallengeJoinDraft.readyMade(preset, level: soft, now: now)
        let water = try #require(draft.tasks.firstIndex { $0.kind == .water })
        draft.tasks[water].name = "  Drink water  "
        draft.tasks[water].amount = 2.5
        let taskId = draft.tasks[water].id
        var opened: [ChallengeRoute] = [.list, .join(preset.id), .setup(draft, isNew: true)]
        var permissionRequests = 0

        try ChallengeJoinDraft.save(
            draft, length: "75", isNew: true, now: now, store: store,
            navigator: .init(replaceAll: { opened = $0.map { [$0] } ?? [] })
        ) { permissionRequests += 1 }

        let saved = try #require(store.challenge(draft.id))
        #expect(saved.level == "soft")
        #expect(saved.missRule == .keepGoing)
        #expect(saved.tasks[water].id == taskId)
        #expect(saved.tasks[water].name == "Drink water")
        #expect(saved.tasks[water].amount == 2.5)
        #expect(opened == [.day(draft.id)])
        #expect(permissionRequests == 1)
    }

    @Test func setupRequiresATaskAndAValidLengthBeforeSaving() throws {
        let now = Date.now
        let store = ChallengeStore()
        var draft = ChallengeJoinDraft.custom(now: now)
        let today = draft.day(at: now)
        draft.name = "  " + String(repeating: "a", count: 65) + "  "
        var opened: ChallengeRoute?
        let navigator = ChallengeNavigator(replaceAll: { opened = $0 })
        var permissionRequests = 0

        func save(length: String) throws {
            try ChallengeJoinDraft.save(
                draft, length: length, isNew: true, pickedStart: today.adding(-1), now: now, store: store, navigator: navigator
            ) {
                permissionRequests += 1
            }
        }

        #expect(throws: ChallengeJoinDraft.Issue.noTasks) { try save(length: "1") }
        draft.tasks = [.init(kind: .other, name: " First thing ")]
        #expect(throws: ChallengeJoinDraft.Issue.invalidLength) { try save(length: "366") }
        #expect(store.challenges.isEmpty)
        #expect(opened == nil)
        try save(length: " 1 ")

        let saved = try #require(store.challenge(draft.id))
        #expect(saved.startsOn == today)
        #expect(saved.endsOn == today)
        #expect(saved.name.count == Challenge.maxNameLength)
        #expect(saved.tasks.first?.name == "First thing")
        #expect(opened == .day(draft.id))
        #expect(permissionRequests == 0)
    }

    @Test func startingAtOneAMFollowsTheChallengeDayAndItsCutoff() throws {
        let monday = try #require(CalendarDay("2027-01-04"))
        let now = try #require(CalendarDay.gregorian.date(bySettingHour: 1, minute: 0, second: 0, of: monday.date()))
        let sunday = monday.adding(-1)
        let store = ChallengeStore()
        let preset = try #require(ChallengePreset.find("75"))
        let hard = try #require(preset.levels.first)
        let draft = ChallengeJoinDraft.readyMade(preset, level: hard, now: now)

        #expect(draft.startsOn == sunday)
        #expect(ChallengeJoinDraft.nextMonday(after: draft.day(at: now)) == monday)
        #expect(ChallengeJoinDraft.startTitle(for: draft.startsOn, today: draft.day(at: now)) == "Start today")
        try ChallengeJoinDraft.save(draft, length: "75", isNew: true, now: now, store: store, navigator: .init()) {}
        let saved = try #require(store.challenge(draft.id))
        #expect(saved.startsOn == sunday)
        #expect(saved.status(today: saved.day(at: now)) == .active)

        var custom = ChallengeJoinDraft.custom(now: now)
        #expect(custom.startsOn == sunday)
        custom.name = "Read every day"
        custom.tasks = [.init(kind: .read, name: "Read")]
        custom.dayEndsAt = 0
        try ChallengeJoinDraft.save(custom, length: "30", isNew: true, now: now, store: store, navigator: .init()) {}
        #expect(store.challenge(custom.id)?.startsOn == monday)
    }

    @Test func editingTasksKeepsExistingCheckoffsAndOtherSettings() throws {
        let today = CalendarDay.today
        let store = ChallengeStore()
        let task = ChallengeTask(kind: .walk, name: "Walk", amount: 30, unit: .minutes)
        var challenge = Challenge(name: "A walk every day", length: 365, tasks: [task], startsOn: today.adding(-10), reminderMinutes: 1200)
        store.save(challenge)
        store.setDone(true, task: task.id, challenge: challenge.id, on: challenge.startsOn)
        var revisedTasks = challenge.tasks
        revisedTasks[0].name = "Brisk walk"
        revisedTasks[0].amount = 45
        revisedTasks.append(.init(kind: .other, name: "Stretch"))
        challenge.color = .ocean
        store.save(challenge)

        ChallengeSettingsScreen.update(\.tasks, to: revisedTasks, challengeId: challenge.id, in: store)

        let saved = try #require(store.challenge(challenge.id))
        #expect(saved.startsOn == challenge.startsOn)
        #expect(saved.color == .ocean)
        #expect(saved.tasks.first?.amount == 45)
        #expect(store.day(saved.id, on: saved.startsOn).isDone(task.id))
    }

    @Test func firstDayEditsUseTheLatestSettingsAndStopWhenTheChallengeStarts() throws {
        let today = CalendarDay.today
        let store = ChallengeStore(now: { today.date() })
        var challenge = Challenge(name: "Read", length: 7, tasks: [.init(kind: .read, name: "Read")], startsOn: today.adding(7))
        store.save(challenge)
        challenge.color = .ocean
        challenge.reminderMinutes = 900
        store.save(challenge)

        ChallengeSettingsScreen.update(\.startsOn, to: today.adding(1), challengeId: challenge.id, in: store)
        let saved = try #require(store.challenge(challenge.id))
        #expect(saved.startsOn == today.adding(1))
        #expect(saved.endsOn == today.adding(7))
        #expect(saved.color == .ocean && saved.reminderMinutes == 900)
        #expect(saved.tasks == challenge.tasks)

        ChallengeSettingsScreen.update(\.startsOn, to: today, challengeId: challenge.id, in: store)
        store.markAllDone(challenge: challenge.id, on: today)
        ChallengeSettingsScreen.update(\.startsOn, to: today.adding(3), challengeId: challenge.id, in: store)
        #expect(store.challenge(challenge.id)?.startsOn == today)
        #expect(store.day(challenge.id, on: today).isComplete(for: challenge))
    }

    @Test func changingTypeOrUnitKeepsEarlierChecksAndTheirMeaning() throws {
        let today = CalendarDay.today, yesterday = today.adding(-1)
        let store = ChallengeStore()
        let move = ChallengeTask(kind: .workout, name: "Move", amount: 30, unit: .minutes)
        let water = ChallengeTask(kind: .water, name: "Water", amount: 1, unit: .gallons)
        let challenge = Challenge(name: "Daily", length: 7, tasks: [move, water], startsOn: yesterday)
        store.save(challenge)
        store.markAllDone(challenge: challenge.id, on: yesterday)
        store.markAllDone(challenge: challenge.id, on: today)
        var edited = challenge.tasks
        edited[0].kind = .other
        edited[0].name = "Meditate"
        edited[1].unit = .liters
        ChallengeSettingsScreen.update(\.tasks, to: edited, challengeId: challenge.id, in: store)

        let saved = try #require(store.challenge(challenge.id))
        #expect(saved.tasks(on: yesterday).map(\.kind) == [.workout, .water])
        #expect(saved.tasks(on: yesterday).last?.unit == .gallons)
        #expect(store.day(saved.id, on: yesterday).isComplete(for: saved))
        #expect(saved.tasks(on: today).map(\.kind) == [.other, .water])
        store.noteSaved(MockNote(occurredAt: .now, type: .workout, content: .text(title: "Yoga"), workoutDurationSeconds: 2700))
        #expect(store.day(saved.id, on: today).doneCount(of: saved) == 0)
        store.setDone(true, task: saved.tasks[0].id, challenge: saved.id, on: today)
        #expect(store.day(saved.id, on: today).doneCount(of: saved) == 1)
        #expect(store.totals(saved).lines.map(\.label) == ["workout", "gallon of water"])
    }
}
