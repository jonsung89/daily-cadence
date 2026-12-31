import Foundation
import Testing
import UIKit
@testable import DailyCadence

/// A server in memory that can be offline or slow.
private final class FakeGoalServer: GoalServer {
    var goals: [UUID: Goal] = [:]
    var days: [UUID: [CalendarDay: GoalCompletion]] = [:]
    var months: [GoalMonth] = []
    var isOffline = false
    var saves = 0
    /// Runs in the middle of a fetch, after the answer was made.
    var duringFetch: (() -> Void)?

    private func check() throws { if isOffline { throw URLError(.notConnectedToInternet) } }

    func save(_ goal: Goal, userId: UUID) async throws {
        try check()
        saves += 1
        goals[goal.id] = goal
    }
    func save(_ completion: GoalCompletion, userId: UUID) async throws {
        try check()
        // The foreign key.
        guard goals[completion.goalId] != nil else { throw URLError(.badServerResponse) }
        saves += 1
        days[completion.goalId, default: [:]][completion.day] = completion
    }
    func remove(_ goalId: UUID, day: CalendarDay, userId: UUID) async throws {
        try check()
        days[goalId]?[day] = nil
    }
    func fetchGoals(userId: UUID) async throws -> [Goal] {
        try check()
        return goals.values.filter { $0.deletedAt == nil }
    }
    func fetchCompletions(userId: UUID, from start: CalendarDay, to end: CalendarDay?) async throws -> [GoalCompletion] {
        try check()
        let answer = days.values.flatMap(\.values).filter { $0.day >= start && (end == nil || $0.day < end!) }
        if let run = duringFetch {
            duringFetch = nil
            run()
            await Task.yield()
        }
        return answer
    }
    func fetchMonths(userId: UUID) async throws -> [GoalMonth] {
        try check()
        return months
    }
}

@MainActor
struct GoalStoreTests {
    private let userId = UUID()
    private let server = FakeGoalServer()

    /// `isDayLoaded` is whether Today already has the notes of every day.
    private func makeStore(root: URL? = nil, notes: [MockNote] = [], isDayLoaded: Bool = true) -> GoalStore {
        let store = GoalStore(root: root, server: server, notesOn: { _ in isDayLoaded ? notes : nil }) { [server] _, _ in
            if server.isOffline { throw URLError(.notConnectedToInternet) }
            return notes
        }
        store.open(for: userId)
        return store
    }

    private func settle(_ store: GoalStore) async throws {
        for _ in 0..<200 where store.hasUnsent { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!store.hasUnsent)
    }

    private func run(_ title: String = "Morning run", at date: Date = .now, type: NoteType = .workout) -> MockNote {
        MockNote(occurredAt: date, type: type, content: .text(title: title))
    }

    private var lastMonth: Date { Calendar.current.date(byAdding: .day, value: -40, to: .now)! }
    private var runGoal: Goal { Goal(name: "Run", counts: [.run], createdAt: lastMonth) }

    // MARK: Counting

    @Test func aMatchingNoteCountsOnceADay() async throws {
        let store = makeStore(), goal = runGoal, first = run(), second = run("Evening run")
        store.save(goal)
        store.noteSaved(first)
        store.noteSaved(second)
        #expect(store.completion(goal.id, on: .today)?.noteId == first.id)
        #expect(store.total(goal.id) == 1)
        try await settle(store)
        #expect(server.days[goal.id]?.count == 1)
    }

    @Test func aNoteThatDoesNotMatchCanStillBeAdded() {
        let store = makeStore(), goal = runGoal, note = run("Dinner", type: .meal)
        store.save(goal)
        store.noteSaved(note)
        #expect(!store.isDone(goal.id, on: .today))
        store.noteSaved(note, replacing: note, choices: [goal.id: true])
        #expect(store.goals(countedBy: note.id, on: .today) == [goal])
    }

    @Test func turningAGoalOffForANoteSticksThroughLaterEdits() {
        let store = makeStore(), goal = runGoal, note = run()
        store.save(goal)
        store.noteSaved(note, choices: [goal.id: false])
        #expect(!store.isDone(goal.id, on: .today))
        store.noteSaved(note, replacing: note)
        #expect(!store.isDone(goal.id, on: .today), "Fixing a typo must not bring it back")
    }

    @Test func aSecondNoteCountsOnceItMovesToItsOwnDay() {
        let store = makeStore(), goal = runGoal, first = run(), second = run("Evening run")
        store.save(goal)
        store.noteSaved(first)
        store.noteSaved(second)
        var moved = second
        moved.occurredAt = Calendar.current.date(byAdding: .day, value: -1, to: .now)
        store.noteSaved(moved, replacing: second)
        #expect(store.completion(goal.id, on: CalendarDay.today.adding(-1))?.noteId == second.id)
        #expect(store.completion(goal.id, on: .today)?.noteId == first.id)
    }

    @Test func theNextAccountLoadsWhileTheLastOneIsStillBusy() async {
        let store = makeStore(), goal = runGoal, other = UUID()
        server.goals[goal.id] = goal
        var next: Task<Void, Never>?
        server.duringFetch = {
            store.resetForUserChange()
            next = Task { await store.load(userId: other) }
        }
        await store.load(userId: userId)
        await next?.value
        #expect(store.hasLoaded && !store.isLoading && store.goals == [goal])
    }

    // MARK: Starting later

    @Test func aGoalWaitsForItsFirstDay() async throws {
        let store = makeStore(), tomorrow = CalendarDay.today.adding(1)
        let waiting = Goal(name: "Run", counts: [.run], startsOn: tomorrow)
        store.save(waiting)
        #expect(store.active.isEmpty && store.upcoming == [waiting])
        #expect(store.active(on: tomorrow) == [waiting])
        let note = run()
        store.noteSaved(note)
        store.noteSaved(note, replacing: note, choices: [waiting.id: true])
        store.checkOff(waiting.id, on: .today)
        #expect(!store.isDone(waiting.id, on: .today))
        #expect(store.quietSince(waiting, today: tomorrow.adding(9)) == nil)

        store.save(waiting.starting(nil))
        store.noteSaved(run())
        #expect(store.active.count == 1 && store.upcoming.isEmpty && store.isDone(waiting.id, on: .today))
    }

    @Test func aNoteMovedToBeforeTheGoalBeganStopsCounting() {
        let store = makeStore(), goal = Goal(name: "Run", counts: [.run], startsOn: .today), note = run()
        store.save(goal)
        store.noteSaved(note)
        #expect(store.isDone(goal.id, on: .today))
        var moved = note
        moved.occurredAt = Calendar.current.date(byAdding: .day, value: -1, to: .now)
        store.noteSaved(moved, replacing: note)
        #expect(!store.isDone(goal.id, on: .today) && !store.isDone(goal.id, on: CalendarDay.today.adding(-1)))
    }

    @Test func movingANoteMovesTheDay() {
        let store = makeStore(), goal = runGoal, note = run()
        store.save(goal)
        store.noteSaved(note)
        var moved = note
        moved.occurredAt = Calendar.current.date(byAdding: .day, value: -2, to: .now)
        store.noteSaved(moved, replacing: note)
        #expect(!store.isDone(goal.id, on: .today))
        #expect(store.isDone(goal.id, on: CalendarDay.today.adding(-2)))
    }

    @Test func deletingANoteTakesItsDayUnlessCheckedByHand() {
        let store = makeStore(), goal = runGoal, note = run()
        store.save(goal)
        store.noteSaved(note)
        store.noteRemoved(note)
        #expect(!store.isDone(goal.id, on: .today))

        store.checkOff(goal.id, on: .today)
        store.noteSaved(note)
        #expect(store.completion(goal.id, on: .today)?.noteId == note.id)
        store.noteRemoved(note)
        #expect(store.completion(goal.id, on: .today)?.noteId == nil)
        #expect(store.isDone(goal.id, on: .today), "The check by hand stays")
    }

    @Test func anotherNoteThatDayTakesOver() {
        let first = run(), second = run("Evening run")
        let store = makeStore(notes: [second]), goal = runGoal
        store.save(goal)
        store.noteSaved(first)
        store.noteRemoved(first)
        #expect(store.completion(goal.id, on: .today)?.noteId == second.id)
    }

    @Test func aNoteTurnedOffForAGoalStaysOffWhenAnotherIsDeleted() {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let off = run(), second = run("Evening run"), goal = runGoal
        var store = makeStore(root: root, notes: [off])
        store.save(goal)
        store.noteSaved(off, choices: [goal.id: false])
        store.noteSaved(second)
        #expect(store.completion(goal.id, on: .today)?.noteId == second.id)
        store.flush()
        // The app starts again.
        store = makeStore(root: root, notes: [off])
        store.noteRemoved(second)
        #expect(!store.isDone(goal.id, on: .today))
        // Deleted and brought back, it's still off.
        store.noteRemoved(off)
        store.noteSaved(off)
        #expect(!store.isDone(goal.id, on: .today))
        store.noteSaved(off, replacing: off, choices: [goal.id: true])
        #expect(store.completion(goal.id, on: .today)?.noteId == off.id)
        // Unchecking the day turns that note off too.
        store.uncheck(goal.id, on: .today)
        store.noteSaved(second)
        store.noteRemoved(second)
        #expect(!store.isDone(goal.id, on: .today))
    }

    @Test func whatHasNotHappenedDoesNotCount() {
        let store = makeStore(), goal = runGoal
        let planned = run(at: .now.addingTimeInterval(3 * 86_400))
        store.save(goal)
        store.noteSaved(planned)
        store.checkOff(goal.id, on: CalendarDay.today.adding(1))
        var cancelled = run()
        cancelled.cancelledAt = .now
        store.noteSaved(cancelled)
        #expect(store.total(goal.id) == 0)
    }

    @Test func notesFromBeforeTheGoalAndPausedGoalsDoNotCountByThemselves() {
        let store = makeStore()
        let new = Goal(name: "Run", counts: [.run])
        let old = run(at: Calendar.current.date(byAdding: .day, value: -3, to: .now)!)
        store.save(new)
        store.noteSaved(old)
        #expect(store.total(new.id) == 0)
        store.setPaused(true, new.id)
        store.noteSaved(run())
        #expect(store.total(new.id) == 0)
    }

    // MARK: Sending and loading

    @Test func checkingOffOfflineIsSentLater() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        server.isOffline = true
        let store = makeStore(root: root), goal = runGoal
        store.save(goal)
        store.checkOff(goal.id, on: .today)
        await store.send()
        store.flush()
        #expect(store.hasUnsent && server.goals.isEmpty)

        let reopened = makeStore(root: root)
        #expect(reopened.goals.map(\.id) == [goal.id] && reopened.isDone(goal.id, on: .today))
        server.isOffline = false
        await reopened.load(userId: userId)
        #expect(!reopened.hasUnsent && reopened.hasLoaded)
        #expect(server.days[goal.id]?[.today]?.byHand == true)
    }

    @Test func aChangeDuringAFetchIsKept() async throws {
        let store = makeStore(), goal = runGoal
        store.save(goal)
        try await settle(store)
        server.duringFetch = { store.checkOff(goal.id, on: .today) }
        await store.load(userId: userId)
        #expect(store.isDone(goal.id, on: .today))
        try await settle(store)
        #expect(store.isDone(goal.id, on: .today) && server.days[goal.id]?[.today] != nil)
    }

    @Test func aFailedLoadKeepsWhatIsHereAndCanBeTriedAgain() async {
        let store = makeStore()
        server.isOffline = true
        await store.load(userId: userId)
        #expect(store.loadFailed && !store.hasLoaded)
        server.isOffline = false
        let goal = runGoal
        server.goals[goal.id] = goal
        await store.retry()
        #expect(store.goals == [goal] && !store.loadFailed)
    }

    @Test func deletingAGoalReachesTheServerAndKeepsItsDays() async throws {
        let store = makeStore(), goal = runGoal
        store.save(goal)
        store.checkOff(goal.id, on: .today)
        try await settle(store)
        store.delete(goal.id)
        try await settle(store)
        #expect(server.goals[goal.id]?.deletedAt != nil && server.days[goal.id]?.count == 1)
        await store.load(userId: userId)
        #expect(store.goals.isEmpty)
    }

    @Test func theTotalCountsOlderMonthsOnce() async throws {
        let store = makeStore(), goal = runGoal
        server.goals[goal.id] = goal
        let old = CalendarDay.today.monthStart.adding(-100).monthStart
        server.days[goal.id] = [
            old: GoalCompletion(goalId: goal.id, day: old, noteId: nil, byHand: true),
            .today: GoalCompletion(goalId: goal.id, day: .today, noteId: nil, byHand: true),
        ]
        server.months = [
            GoalMonth(goalId: goal.id, month: old, daysDone: 1),
            GoalMonth(goalId: goal.id, month: CalendarDay.today.monthStart, daysDone: 1),
        ]
        await store.load(userId: userId)
        #expect(store.total(goal.id) == 2 && !store.isDone(goal.id, on: old))
        await store.loadMonth(containing: old.date())
        #expect(store.total(goal.id) == 2 && store.isDone(goal.id, on: old))
    }

    // MARK: Before the goals are here

    @Test func aNoteFromBeforeTheGoalsLoadedCountsOnceTheyHave() async throws {
        let goal = runGoal, store = makeStore(), note = run(), dinner = run("Dinner", type: .meal)
        server.goals[goal.id] = goal
        store.noteSaved(note)
        store.noteSaved(dinner)
        await store.load(userId: userId)
        #expect(store.completion(goal.id, on: .today)?.noteId == note.id)
        try await settle(store)
        #expect(server.days[goal.id]?[.today]?.noteId == note.id)
    }

    @Test func notesFromBeforeTheGoalsLoadedSurviveReopeningAndDeleting() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let goal = runGoal, note = run(), yesterday = CalendarDay.today.adding(-1), gone = run(at: yesterday.date())
        server.goals[goal.id] = goal
        server.days[goal.id] = [yesterday: GoalCompletion(goalId: goal.id, day: yesterday, noteId: gone.id, byHand: false)]
        server.isOffline = true
        let store = makeStore(root: root)
        await store.load(userId: userId)
        store.noteSaved(note)
        store.noteRemoved(gone)
        store.resetForUserChange()
        store.flush()

        server.isOffline = false
        let reopened = makeStore(root: root)
        await reopened.load(userId: userId)
        try await settle(reopened)
        #expect(server.days[goal.id]?.keys.sorted() == [.today])
        #expect(server.days[goal.id]?[.today]?.noteId == note.id)
    }

    @Test func loadingDoesNotUndoAChoiceOrCountForANewerGoal() async throws {
        let store = makeStore(), goal = runGoal, note = run()
        store.save(goal)
        store.noteSaved(note, choices: [goal.id: false])
        let newer = Goal(name: "Jog", counts: [.run])
        store.save(newer)
        try await settle(store)
        await store.load(userId: userId)
        #expect(!store.isDone(goal.id, on: .today) && !store.isDone(newer.id, on: .today))
    }

    // MARK: Days from before what's been fetched

    /// A goal done four months ago by `note`, known here only as a count.
    private func oldDay(notes: [MockNote] = [], byHand: Bool = false) async -> (GoalStore, Goal, MockNote, CalendarDay) {
        let date = Calendar.current.date(byAdding: .month, value: -4, to: .now)!
        let goal = Goal(name: "Run", counts: [.run], createdAt: date.addingTimeInterval(-86_400 * 9))
        let note = run(at: date), day = CalendarDay(date)
        server.goals[goal.id] = goal
        server.days[goal.id] = [day: GoalCompletion(goalId: goal.id, day: day, noteId: note.id, byHand: byHand)]
        server.months = [GoalMonth(goalId: goal.id, month: day.monthStart, daysDone: 1)]
        let store = makeStore(notes: notes)
        await store.load(userId: userId)
        #expect(store.completion(goal.id, on: day) == nil && store.total(goal.id) == 1)
        return (store, goal, note, day)
    }

    @Test func deletingAnOldNoteTakesItsDay() async throws {
        let (store, goal, note, day) = await oldDay()
        store.noteRemoved(note)
        try await settle(store)
        #expect(server.days[goal.id]?[day] == nil)
        #expect(store.total(goal.id) == 0)
    }

    @Test func deletingAnOldNoteKeepsADayCheckedByHandOrCountedByAnother() async throws {
        let (store, goal, note, day) = await oldDay(byHand: true)
        store.noteRemoved(note)
        try await settle(store)
        #expect(server.days[goal.id]?[day]?.noteId == nil && store.total(goal.id) == 1)

        let other = run("Evening run", at: day.date().addingTimeInterval(3600))
        let (second, goal2, note2, day2) = await oldDay(notes: [other])
        second.noteRemoved(note2)
        try await settle(second)
        #expect(server.days[goal2.id]?[day2]?.noteId == other.id)
    }

    @Test func deletingAnOldNoteOfflineIsFinishedAfterReopening() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, goal, note, day) = await oldDay()
        let store = makeStore(root: root)
        await store.load(userId: userId)
        server.isOffline = true
        store.noteRemoved(note)
        try await Task.sleep(for: .milliseconds(30))
        #expect(store.hasUnsent)
        store.flush()

        server.isOffline = false
        let reopened = makeStore(root: root)
        await reopened.load(userId: userId)
        try await settle(reopened)
        #expect(server.days[goal.id]?[day] == nil)
    }

    @Test func undoingTheDeletionOfAnOldNoteKeepsItsDay() async throws {
        let (store, goal, note, day) = await oldDay()
        store.noteRemoved(note)
        store.noteSaved(note)
        try await settle(store)
        #expect(server.days[goal.id]?[day]?.noteId == note.id && store.total(goal.id) == 1)
    }

    @Test func movingAnOldNoteMovesItsDay() async throws {
        let (store, goal, note, day) = await oldDay()
        var moved = note
        moved.occurredAt = .now
        store.noteSaved(moved, replacing: note)
        try await settle(store)
        #expect(server.days[goal.id]?[day] == nil)
        #expect(server.days[goal.id]?[.today]?.noteId == note.id)
        #expect(store.total(goal.id) == 1)
    }

    /// Moved to today without a connection, then changed so it no longer
    /// counts, before the old day could be fetched.
    @Test(arguments: [true, false])
    func aMoveThatIsStillWaitingFollowsLaterChanges(_ isMeal: Bool) async throws {
        let (store, goal, note, day) = await oldDay()
        server.isOffline = true
        var moved = note
        moved.occurredAt = .now
        store.noteSaved(moved, replacing: note)
        var changed = moved
        if isMeal { changed.type = .meal }
        store.noteSaved(changed, replacing: moved, choices: isMeal ? [:] : [goal.id: false])
        server.isOffline = false
        await store.retry()
        try await settle(store)
        #expect(server.days[goal.id]?[day] == nil && server.days[goal.id]?[.today] == nil)
        #expect(!store.isDone(goal.id, on: .today))
    }

    /// The server's number for the month still has the day in it.
    @Test func aDayTakenBackOfflineStaysTakenBackAfterReopening() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let goal = Goal(name: "Run", counts: [.run], createdAt: Calendar.current.date(byAdding: .month, value: -6, to: .now)!)
        let day = CalendarDay.today.monthStart.adding(-100)
        server.goals[goal.id] = goal
        server.days[goal.id] = [day: GoalCompletion(goalId: goal.id, day: day, noteId: nil, byHand: true)]
        server.months = [GoalMonth(goalId: goal.id, month: day.monthStart, daysDone: 1)]
        let store = makeStore(root: root)
        await store.load(userId: userId)
        await store.loadMonth(containing: day.date())
        server.isOffline = true
        store.uncheck(goal.id, on: day)
        #expect(store.total(goal.id) == 0)
        store.flush()

        let reopened = makeStore(root: root)
        #expect(!reopened.isDone(goal.id, on: day) && reopened.total(goal.id) == 0)
        #expect(reopened.counts(from: day.monthStart)[goal.id, default: 0] == 0)
    }

    @Test(arguments: [true, false])
    func anOldDayChangedOnAnotherPhoneIsCorrected(_ reopens: Bool) async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let goal = Goal(name: "Run", createdAt: Calendar.current.date(byAdding: .month, value: -6, to: .now)!)
        let month = CalendarDay.today.monthStart.adding(-100).monthStart, kept = month.adding(1), gone = month.adding(2)
        func done(_ day: CalendarDay) -> GoalCompletion { GoalCompletion(goalId: goal.id, day: day, noteId: nil, byHand: true) }
        server.goals[goal.id] = goal
        server.days[goal.id] = [kept: done(kept), gone: done(gone)]
        server.months = [GoalMonth(goalId: goal.id, month: month, daysDone: 2)]
        var store = makeStore(root: root)
        await store.load(userId: userId)
        await store.loadMonth(containing: month.date())
        #expect(store.total(goal.id) == 2)
        store.flush()

        server.days[goal.id]?[gone] = nil
        server.months = [GoalMonth(goalId: goal.id, month: month, daysDone: 1)]
        if reopens { store = makeStore(root: root) }
        await store.load(userId: userId)
        #expect(store.total(goal.id) == 1 && store.counts(from: month)[goal.id] == 1)
        // The right days come back without anyone asking for the month.
        for _ in 0..<200 where !store.isDone(goal.id, on: kept) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.isDone(goal.id, on: kept) && !store.isDone(goal.id, on: gone))
        #expect(store.total(goal.id) == 1)
    }

    @Test func addingANoteToAnOldDayKeepsWhatWasThere() async throws {
        let (store, goal, first, day) = await oldDay()
        let second = run("Evening run", at: day.date().addingTimeInterval(3600))
        store.noteSaved(second)
        try await settle(store)
        #expect(server.days[goal.id]?[day]?.noteId == first.id && store.total(goal.id) == 1)
        store.noteRemoved(second)
        try await settle(store)
        #expect(server.days[goal.id]?[day]?.noteId == first.id)
    }

    @Test func aNoteOnAnOldDayCheckedByHandLeavesTheCheckWhenDeleted() async throws {
        let (store, goal, _, day) = await oldDay()
        server.days[goal.id]?[day] = GoalCompletion(goalId: goal.id, day: day, noteId: nil, byHand: true)
        let note = run(at: day.date().addingTimeInterval(3600))
        store.noteSaved(note)
        try await settle(store)
        #expect(server.days[goal.id]?[day] == GoalCompletion(goalId: goal.id, day: day, noteId: note.id, byHand: true))
        store.noteRemoved(note)
        try await settle(store)
        #expect(server.days[goal.id]?[day] == GoalCompletion(goalId: goal.id, day: day, noteId: nil, byHand: true))
    }

    @Test func aNoteAddedToAnOldDayAndDeletedOfflineChangesNothing() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, goal, first, day) = await oldDay()
        let store = makeStore(root: root)
        await store.load(userId: userId)
        server.isOffline = true
        let second = run("Evening run", at: day.date().addingTimeInterval(3600))
        store.noteSaved(second)
        #expect(store.isDone(goal.id, on: day))
        store.noteRemoved(second)
        #expect(!store.isDone(goal.id, on: day))
        store.flush()

        server.isOffline = false
        let reopened = makeStore(root: root)
        await reopened.load(userId: userId)
        try await settle(reopened)
        #expect(server.days[goal.id]?[day]?.noteId == first.id && reopened.total(goal.id) == 1)
    }

    @Test func checkingOffAnOldDayByHandKeepsItsNote() async throws {
        let (store, goal, note, day) = await oldDay()
        store.checkOff(goal.id, on: day)
        try await settle(store)
        #expect(server.days[goal.id]?[day] == GoalCompletion(goalId: goal.id, day: day, noteId: note.id, byHand: true))
    }

    @Test func anotherNoteTakesOverOnADayTodayHasNotLoaded() async throws {
        let first = run(), second = run("Evening run"), goal = runGoal
        server.goals[goal.id] = goal
        server.days[goal.id] = [.today: GoalCompletion(goalId: goal.id, day: .today, noteId: first.id, byHand: false)]
        let store = makeStore(notes: [second], isDayLoaded: false)
        await store.load(userId: userId)
        server.isOffline = true
        store.noteRemoved(first)
        try await Task.sleep(for: .milliseconds(30))
        #expect(store.hasUnsent && store.isDone(goal.id, on: .today), "Kept until the day's notes are known")

        server.isOffline = false
        await store.retry()
        try await settle(store)
        #expect(server.days[goal.id]?[.today]?.noteId == second.id)
    }

    @Test func theOnlyNoteOnADayTodayHasNotLoadedTakesIt() async throws {
        let note = run(), goal = runGoal
        server.goals[goal.id] = goal
        server.days[goal.id] = [.today: GoalCompletion(goalId: goal.id, day: .today, noteId: note.id, byHand: false)]
        let store = makeStore(isDayLoaded: false)
        await store.load(userId: userId)
        store.noteRemoved(note)
        try await settle(store)
        #expect(server.days[goal.id]?[.today] == nil && !store.isDone(goal.id, on: .today))
    }

    @Test func signingOutForgetsEverything() async throws {
        let store = makeStore(), goal = runGoal
        store.save(goal)
        try await settle(store)
        store.resetForUserChange()
        #expect(store.goals.isEmpty && store.total(goal.id) == 0)
    }
}

@MainActor
struct GoalModelTests {
    private func note(_ title: String, _ type: NoteType, activity: String? = nil, _ entries: [WorkoutEntry] = []) -> MockNote {
        var note = MockNote(occurredAt: .now, type: type, content: .text(title: title))
        note.workoutActivity = activity
        note.workoutEntries = entries
        return note
    }

    @Test func runsAndWalksAreToldApart() {
        #expect(GoalSource.run.matches(note("Easy run", .workout)))
        #expect(GoalSource.run.matches(note("Went jogging", .activity)))
        #expect(!GoalSource.run.matches(note("Ran errands", .activity)))
        #expect(!GoalSource.run.matches(note("Brunch", .meal)))
        #expect(!GoalSource.run.matches(note("Running late", .general)))
        #expect(GoalSource.walk.matches(note("Walked the river loop", .activity)))
        #expect(!GoalSource.walk.matches(note("Easy run", .workout)))
    }

    @Test func pickedDaysAreOnlyUsedWhileTheyAreOn() {
        let goal = Goal(name: "Read", timesPerWeek: 5, weekdays: [2, 4])
        #expect(goal.onSetDays(true).target == 2)
        #expect(goal.onSetDays(false).target == 5 && goal.onSetDays(false).weekdays.isEmpty)
    }

    @Test func aWorkoutFromAppleHealthIsAWorkout() {
        let session = HealthSession(recordings: [HealthWorkout(
            id: UUID(), activityName: "Cycling", systemImage: "bicycle", start: .now, end: .now,
            energyKcal: nil, distanceMeters: nil, sourceName: "Apple Watch"
        )])
        #expect(GoalSource.workout.matches(HealthAutoImporter.note(for: session)))
        #expect(!GoalSource.workout.matches(note("Cycling", .activity)))
    }

    /// The editor's goal chips and saving go by the same note.
    @Test func aDraftCountsLikeTheNoteItSavesAs() throws {
        let draft = NoteDraftStore()
        draft.insertMedia(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1))
        let saved = try #require(draft.makeNote(defaultDate: .now))
        #expect(GoalSource.media.matches(draft.preview(defaultDate: .now)) && GoalSource.media.matches(saved))
        #expect(!GoalSource.media.matches(NoteDraftStore().preview(defaultDate: .now)))

        let session = HealthSession(recordings: [HealthWorkout(
            id: UUID(), activityName: "Cycling", systemImage: "bicycle", start: .now, end: .now,
            energyKcal: nil, distanceMeters: nil, sourceName: "Apple Watch"
        )])
        let ride = HealthAutoImporter.note(for: session)
        let editing = NoteDraftStore()
        editing.populate(from: ride)
        #expect(GoalSource.workout.matches(editing.preview(from: ride, defaultDate: .now)))
    }

    @Test func calendarDaysRoundTrip() {
        let day = CalendarDay("2026-12-31")!
        #expect(day.string == "2026-12-31" && day.adding(1).string == "2027-01-01")
        #expect(day.monthStart.string == "2026-12-01" && CalendarDay(day.date()) == day)
        #expect(CalendarDay("2026-12") == nil)
    }

    @Test func theWeekStartsWhereTheRegionStartsIt() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let wednesday = CalendarDay("2026-12-30")!
        calendar.firstWeekday = 2
        #expect(Goal.week(of: wednesday, calendar: calendar).first?.string == "2026-12-28")
        calendar.firstWeekday = 1
        #expect(Goal.week(of: wednesday, calendar: calendar).first?.string == "2026-12-27")
        #expect(Goal.ordered([1, 2, 7], calendar: calendar) == [1, 2, 7])
    }

    @Test func everyReadyMadeGoalIsComplete() {
        #expect(GoalPreset.all.count == 16 && Set(GoalPreset.all.map(\.id)).count == 16)
        for symbol in GoalPreset.all.map(\.symbol) + GoalPreset.symbols {
            #expect(UIImage(systemName: symbol) != nil, "\(symbol)")
        }
        for preset in GoalPreset.all {
            #expect(!preset.nudge.contains("—") && preset.makeGoal().preset == preset.id)
        }
    }

    @Test func newYearCardOnlyShowsAroundNewYear() {
        func year(_ day: String) -> Int? { NewYearCard.year(on: CalendarDay(day)!.date()) }
        #expect(year("2026-12-25") == nil && year("2026-12-26") == 2027)
        #expect(year("2027-01-14") == 2027 && year("2027-01-15") == nil)
    }

    @Test func januaryIsOfferedFromOctoberOn() {
        #expect(Goal.newYear(from: CalendarDay("2026-09-30")!) == nil)
        #expect(Goal.newYear(from: CalendarDay("2026-10-01")!) == CalendarDay("2027-01-01"))
        #expect(Goal.newYear(from: CalendarDay("2026-12-31")!) == CalendarDay("2027-01-01"))
        #expect(Goal.newYear(from: CalendarDay("2027-01-01")!) == nil)
    }

    @Test func goalsSavedBeforeStartDatesStillOpen() throws {
        let data = try JSONEncoder().encode(Goal(name: "Run", startsOn: CalendarDay("2027-01-01")))
        #expect(try JSONDecoder().decode(Goal.self, from: data).startsOn == CalendarDay("2027-01-01"))
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["startsOn"] = nil
        #expect(try JSONDecoder().decode(Goal.self, from: JSONSerialization.data(withJSONObject: old)).startsOn == nil)
    }

    @Test func goalChoicesStayInADraft() throws {
        let draft = NoteDraftStore(), id = UUID()
        draft.goals = [id: true]
        let data = try JSONEncoder().encode(draft.contents)
        let restored = NoteDraftStore()
        restored.contents = try JSONDecoder().decode(NoteDraftStore.Contents.self, from: data)
        #expect(restored.goals == [id: true])
    }

    // MARK: Reminders

    /// Monday 4 January 2027, 9:00, in a week that starts on Monday.
    private var monday: Date { CalendarDay("2027-01-04")!.date().addingTimeInterval(9 * 3600) }
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        return calendar
    }

    private func days(_ goal: Goal, done: Set<String> = []) -> [String] {
        GoalReminderScheduler.plan([goal], now: monday, calendar: calendar) { done.contains($1.string) }
            .map { CalendarDay($0.date).string }
    }

    @Test func setDaysAreRemindedUnlessDone() {
        let goal = Goal(name: "Run", weekdays: [2, 4], reminderMinutes: 17 * 60)
        #expect(days(goal) == ["2027-01-04", "2027-01-06", "2027-01-11", "2027-01-13"])
        #expect(days(goal, done: ["2027-01-04"]).first == "2027-01-06")
    }

    @Test func setDaysGoQuietOnceTheWeekIsFull() {
        let goal = Goal(name: "Run", weekdays: [2, 4], reminderMinutes: 17 * 60)
        #expect(days(goal, done: ["2027-01-04", "2027-01-05"]) == ["2027-01-11", "2027-01-13"])
    }

    @Test func aTimeThatPassedIsNotReminded() {
        #expect(days(Goal(name: "Run", weekdays: [2], reminderMinutes: 8 * 60)) == ["2027-01-11"])
    }

    @Test func anyDaysGoesQuietOnceTheWeekIsFull() {
        let goal = Goal(name: "Run", timesPerWeek: 3, reminderMinutes: 17 * 60)
        #expect(days(goal).count { $0 < "2027-01-11" } == 3)
        let full = days(goal, done: ["2027-01-04", "2027-01-05", "2027-01-06"])
        #expect(full.allSatisfy { $0 >= "2027-01-11" } && full.count == 3)
    }

    @Test func aWaitingGoalIsQuietUntilItsFirstDay() {
        var goal = Goal(name: "Run", weekdays: [2, 4], reminderMinutes: 17 * 60, startsOn: CalendarDay("2027-01-06"))
        #expect(days(goal) == ["2027-01-06", "2027-01-11", "2027-01-13", "2027-01-18"])
        // Further off than reminders are usually set for.
        goal.startsOn = CalendarDay("2027-03-01")
        #expect(days(goal) == ["2027-03-01", "2027-03-03", "2027-03-08", "2027-03-10"])
    }

    @Test func pausedGoalsAndTooManyReminders() {
        var goal = Goal(name: "Run", timesPerWeek: 7, reminderMinutes: 17 * 60)
        let many = (0..<5).map { Goal(name: "\($0)", timesPerWeek: 7, reminderMinutes: 600 + $0) }
        #expect(GoalReminderScheduler.plan(many, now: monday, calendar: calendar) { _, _ in false }.count == GoalReminderScheduler.cap)
        goal.pausedAt = .now
        #expect(days(goal).isEmpty)
    }
}

/// The real repository and Supabase SDK, with only the network replaced.
@MainActor
struct GoalRepositoryTests {
    @Test func whatIsSentClearsOldValues() async throws {
        let server = StubServer()
        let repository = GoalRepository(client: server.client)
        // The stub knows no goals table, so the request fails after it's logged.
        try? await repository.save(Goal(name: "Run", weekdays: [2, 4], counts: [.run]), userId: UUID())
        let sent = try #require(server.requests.last { $0.path.hasSuffix("/goals") })
        #expect(sent.method == "POST" && sent.json["name"] as? String == "Run")
        #expect(sent.json["weekdays"] as? [Int] == [2, 4] && sent.json["counts"] as? [String] == ["run"])
        for column in ["reminder_minutes", "starts_on", "paused_at", "deleted_at", "preset"] {
            #expect(sent.json[column] is NSNull, "\(column) must be sent as null, or turning it off wouldn't stick")
        }
        try? await repository.save(Goal(name: "Run", startsOn: CalendarDay("2027-01-01")), userId: UUID())
        #expect(server.requests.last { $0.path.hasSuffix("/goals") }?.json["starts_on"] as? String == "2027-01-01")
    }
}
