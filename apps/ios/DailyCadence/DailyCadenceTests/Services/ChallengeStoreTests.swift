import Foundation
import Supabase
import Testing
import UIKit
@testable import DailyCadence

/// The same read, compare and write rules as the two tables.
final class ChallengeTestServer: ChallengeServer {
    var tableError: String?
    var fetchCount = 0
    var offline = false
    var challenges: [UUID: ChallengeVersion<Challenge>] = [:]
    var days: [String: ChallengeVersion<ChallengeDay>] = [:]
    var challengePages: [ClosedRange<Int>] = []
    var dayPages: [ClosedRange<Int>] = []
    var beforeDayWrite: (() -> Void)?
    var loseDeleteReply = false
    /// The second page of days doesn't arrive.
    var failsSecondDayPage = false

    private func check() throws {
        if offline { throw URLError(.notConnectedToInternet) }
        if let tableError { throw PostgrestError(code: tableError, message: "Missing table") }
    }

    func challenges(userId: UUID, range: ClosedRange<Int>) async throws -> [Challenge] {
        fetchCount += 1
        try check()
        challengePages.append(range)
        return Array(challenges.values.map(\.state).sorted { $0.id.uuidString < $1.id.uuidString }
            .dropFirst(range.lowerBound).prefix(range.count))
    }

    func days(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDay] {
        try check()
        dayPages.append(range)
        if failsSecondDayPage, range.lowerBound > 0 { throw URLError(.networkConnectionLost) }
        return Array(days.values.map(\.state).sorted { $0.id < $1.id }.dropFirst(range.lowerBound).prefix(range.count))
    }

    func days(for id: UUID, userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDay] {
        try check()
        return Array(days.values.map(\.state).filter { $0.challengeId == id }.sorted { $0.day < $1.day }
            .dropFirst(range.lowerBound).prefix(range.count))
    }

    func deleteDays(for id: UUID, userId: UUID) async throws {
        try check()
        #expect(challenges[id]?.state.deletedAt != nil)
        days = days.filter { $0.value.state.challengeId != id }
        if loseDeleteReply { throw URLError(.networkConnectionLost) }
    }

    func challenge(_ id: UUID, userId: UUID) async throws -> ChallengeVersion<Challenge>? {
        try check()
        return challenges[id]
    }

    func day(_ id: UUID, on day: CalendarDay, userId: UUID) async throws -> ChallengeVersion<ChallengeDay>? {
        try check()
        return days[ChallengeDay(challengeId: id, day: day).id]
    }

    func save(_ challenge: Challenge, userId: UUID, replacing version: String?) async throws -> Bool {
        try check()
        guard challenges[challenge.id]?.updated_at == version else { return false }
        challenges[challenge.id] = .init(state: challenge, updated_at: UUID().uuidString)
        return true
    }

    func save(_ day: ChallengeDay, userId: UUID, replacing version: String?) async throws -> Bool {
        try check()
        let write = beforeDayWrite
        beforeDayWrite = nil
        write?()
        try check()
        guard challenges[day.challengeId] != nil, days[day.id]?.updated_at == version else { return false }
        days[day.id] = .init(state: day, updated_at: UUID().uuidString)
        return true
    }
}

/// The day table is reachable while Storage is down.
private final class PhotoStorage: MediaStorage {
    nonisolated let providerId = "stub"
    private var offline = true
    func reconnect() { offline = false }

    func upload(_ data: Data, contentType: String, userId: UUID, filename: String) async throws -> MediaRef {
        if offline { throw URLError(.notConnectedToInternet) }
        return MediaRef(provider: providerId, path: filename)
    }

    func signedURL(for ref: MediaRef, ttlSeconds: Int) async throws -> URL { throw URLError(.unsupportedURL) }
    func delete(_ ref: MediaRef) async throws {
        if offline { throw URLError(.notConnectedToInternet) }
    }
}

@MainActor
struct ChallengeStoreTests {
    private let user = UUID()
    private let server = ChallengeTestServer()
    private let files = ChallengeFiles(root: nil)
    private let today = CalendarDay("2027-01-12")!
    private var now: Date { today.date().addingTimeInterval(12 * 3600) }
    private var challenge: Challenge {
        Challenge(name: "This month", length: 30, tasks: [
            .init(kind: .water, name: "Water"), .init(kind: .photo, name: "Photo")
        ], startsOn: today.adding(-2), createdAt: today.adding(-2).date())
    }

    private func phone(media: (any MediaStorage)? = nil) -> ChallengeStore {
        let store = ChallengeStore(server: server, media: media, files: files, now: { now })
        store.open(for: user)
        return store
    }

    @Test func unsentWorkSurvivesSignOutAndRestartOnlyForItsOwner() async throws {
        let first = phone(), item = challenge
        server.offline = true
        first.save(item)
        first.setDone(true, task: item.tasks[0].id, challenge: item.id, on: today)
        await first.load(userId: user)
        #expect(first.loadFailed && first.hasUnsent)
        first.resetForUserChange()
        let other = UUID()
        first.open(for: other)
        #expect(first.challenges.isEmpty && !first.hasUnsent && first.allDays(item.id).isEmpty)
        let reopened = phone()
        #expect(reopened.challenge(item.id)?.name == item.name)
        #expect(reopened.day(item.id, on: today).isDone(item.tasks[0].id))
        server.offline = false
        await reopened.retry()
        #expect(!reopened.hasUnsent)
        #expect(server.days.values.first?.state.isDone(item.tasks[0].id) == true)
        server.offline = true
        reopened.delete(item.id)
        await reopened.retry()
        #expect(reopened.hasUnsent)
        reopened.erase(userId: user)
        let erased = phone()
        #expect(!erased.hasUnsent && erased.allDays(item.id).isEmpty)
    }

    @Test func twoPhonesAndAnEditWhileTheWriteIsInFlight() async throws {
        let first = phone(), item = challenge
        first.save(item)
        await first.retry()
        let second = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        first.setDone(true, task: item.tasks[0].id, challenge: item.id, on: today)
        first.keepGoing(item.id)
        await first.retry()
        var renamed = item
        renamed.name = "Together"
        second.save(renamed)
        second.setDone(true, task: item.tasks[1].id, challenge: item.id, on: today)
        let key = first.day(item.id, on: today).id
        server.beforeDayWrite = {
            // A third write beats the compare and write. Another local edit
            // must also survive the response to the older request.
            var newer = first.day(item.id, on: today)
            newer.mark = .heart
            newer.markChangedAt = now.addingTimeInterval(30)
            server.days[key] = .init(state: newer, updated_at: "new")
            second.setMark(.star, challenge: item.id, on: today)
        }
        await second.retry()
        let sent = try #require(server.days[key]?.state)
        #expect(sent.isComplete(for: item) && sent.mark == .star)
        #expect(server.challenges[item.id]?.state.name == "Together")
        #expect(server.challenges[item.id]?.state.keptGoing.count == 2)
        #expect(!second.hasUnsent)
        await first.load(userId: user)
        #expect(first.day(item.id, on: today) == sent)

        // Beaten to it again, with nothing new here to send it a second time.
        server.beforeDayWrite = {
            var newer = sent
            newer.entries[item.tasks[0].id] = .init(isDone: false, byHand: false, changedAt: now.addingTimeInterval(90))
            server.days[key] = .init(state: newer, updated_at: "newer")
        }
        second.setMark(.smile, challenge: item.id, on: today)
        await second.retry()
        let last = try #require(server.days[key]?.state)
        #expect(last.mark == .smile && !last.isDone(item.tasks[0].id) && last.isDone(item.tasks[1].id))
        #expect(second.day(item.id, on: today) == last && !second.hasUnsent)
    }

    @Test func aLateRenameKeepsTheRestartAndCannotUndoDeletion() async throws {
        let first = phone()
        var item = challenge
        first.save(item)
        first.keepGoing(item.id)
        await first.retry()
        let second = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        item = try #require(second.challenge(item.id))
        #expect(!item.keptGoing.isEmpty)
        first.startOver(item.id)
        await first.retry()
        item.name = "New name"
        second.save(item)
        await second.retry()
        let renamed = try #require(server.challenges[item.id]?.state)
        #expect(renamed.name == item.name && renamed.startsOn == today)
        #expect(renamed.earlierTries == [.init(start: item.startsOn, end: today.adding(-1), tasks: item.tasks)])
        #expect(renamed.keptGoing.isEmpty)
        first.delete(item.id)
        await first.retry()
        item.name = "One more edit"
        second.save(item)
        await second.retry()
        #expect(second.challenge(item.id) == nil && server.challenges[item.id]?.state.deletedAt != nil)
    }

    @Test func aRenameOnAnotherPhoneKeepsTheNewListAndTheOldDays() async throws {
        let first = phone()
        var item = challenge
        first.save(item)
        first.markAllDone(challenge: item.id, on: today.adding(-1))
        await first.retry()
        let second = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        var edit = item
        let added = ChallengeTask(kind: .journal, name: "Write")
        edit.tasks[0] = added
        first.save(edit)
        await first.retry()
        item.name = "Renamed"
        second.save(item)
        await second.retry()
        await first.load(userId: user)
        let saved = try #require(first.challenge(item.id))
        #expect(saved.name == item.name && saved.tasks.first?.id == added.id)
        #expect(saved.removedTasks.first?.id == item.tasks[0].id)
        #expect(saved.tasks(on: today.adding(-1)).count == 2)
        #expect(first.day(item.id, on: today.adding(-1)).isComplete(for: saved))
    }

    @Test func raisingTargetsKeepsChecksThroughAMergeUntilTheNoteChanges() async throws {
        let first = phone()
        var item = challenge
        let move = ChallengeTask(kind: .workout, name: "Move", amount: 45, unit: .minutes)
        let water = ChallengeTask(kind: .water, name: "Water", amount: 1, unit: .gallons)
        item.tasks = [move, water]
        first.save(item)
        await first.load(userId: user)
        let note = MockNote(occurredAt: now, type: .workout, content: .text(title: "Yoga"), workoutDurationSeconds: 2700)
        first.noteSaved(note)
        first.setDone(true, task: water.id, challenge: item.id, on: today)
        await first.retry()
        item.tasks[0].amount = 60
        item.tasks[1].amount = 2
        first.save(item)
        await first.retry()
        let second = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        second.noteSaved(note, replacing: note)
        await second.retry()
        #expect(second.day(item.id, on: today).isComplete(for: item))
        #expect(second.totals(item).lines.map(\.value) == ["1", "1"])
        var shorter = note
        shorter.workoutDurationSeconds = 1200
        second.noteSaved(shorter, replacing: note)
        await second.retry()
        await first.load(userId: user)
        #expect(!first.day(item.id, on: today).isDone(move.id))
        #expect(first.totals(item).lines.map(\.value) == ["1"])
    }

    @Test func uncheckingAlsoTurnsOffTheSpareWorkoutUntilANewOneArrives() async {
        let store = phone()
        var item = challenge
        let task = ChallengeTask(kind: .workout, name: "Move")
        item.tasks = [task]
        store.save(item)
        await store.load(userId: user)
        func workout() -> MockNote { MockNote(occurredAt: now, type: .workout, content: .text(title: "Yoga")) }
        store.noteSaved(workout())
        store.noteSaved(workout())
        await store.retry()
        #expect(store.day(item.id, on: today).isDone(task.id))
        store.setDone(false, task: task.id, challenge: item.id, on: today)
        await store.retry()
        #expect(!store.day(item.id, on: today).isDone(task.id))
        #expect(server.days.values.first?.state.isDone(task.id) == false)
        let fresh = workout()
        store.noteSaved(fresh)
        await store.retry()
        #expect(server.days.values.first?.state.entries[task.id]?.noteId == fresh.id)
    }

    @Test func aSuccessfulWriteCannotClearANewerEditOrReopenASignedOutAccount() async {
        let store = phone(), item = challenge
        store.save(item)
        await store.retry()
        server.beforeDayWrite = {
            store.setDone(false, task: item.tasks[0].id, challenge: item.id, on: today)
        }
        store.setDone(true, task: item.tasks[0].id, challenge: item.id, on: today)
        await store.retry()
        #expect(server.days.values.first?.state.entries[item.tasks[0].id]?.isDone == false)
        #expect(!store.hasUnsent)
        server.beforeDayWrite = {
            store.resetForUserChange()
            store.open(for: UUID())
        }
        store.setMark(.heart, challenge: item.id, on: today)
        await store.retry()
        #expect(store.challenges.isEmpty && store.allDays(item.id).isEmpty && !store.hasUnsent)
        let reopened = phone()
        #expect(reopened.day(item.id, on: today).mark == .heart)
        await reopened.retry()
        #expect(!reopened.hasUnsent)
    }

    @Test func aNoteSavedBeforeLoadingCanBeRemovedOnAnotherPhone() async {
        var item = challenge
        item.tasks = [.init(kind: .journal, name: "Write")]
        server.challenges[item.id] = .init(state: item, updated_at: "1")
        let first = phone()
        let note = MockNote(occurredAt: now, type: .general, content: .text(title: "Snow day"))
        first.noteSaved(note)
        first.resetForUserChange()
        let next = phone()
        await next.load(userId: user)
        #expect(next.day(item.id, on: today).isComplete(for: item))
        let other = ChallengeStore(server: server, now: { now.addingTimeInterval(10) })
        await other.load(userId: user)
        other.noteRemoved(note)
        await other.retry()
        await next.load(userId: user)
        #expect(!next.day(item.id, on: today).isComplete(for: item))
    }

    @Test func foregroundAndDayPageShareFreshChecksAndDoNotRetryAFailure() async {
        var clock = now
        var item = challenge
        item.startsOn = today.adding(-1)
        let first = phone()
        first.save(item)
        await first.retry()
        let second = ChallengeStore(server: server, now: { clock })
        await second.load(userId: user)
        #expect(second.missedDay(item) == item.startsOn)
        first.markAllDone(challenge: item.id, on: item.startsOn)
        await first.retry()
        let count = server.fetchCount
        clock.addTimeInterval(45)
        await second.refreshIfNeeded()
        #expect(server.fetchCount == count)
        clock.addTimeInterval(20)
        async let foreground: Void = second.refreshIfNeeded()
        let ready = await second.prepareForMissedDays()
        await foreground
        #expect(ready && second.missedDay(item) == nil)
        #expect(second.day(item.id, on: item.startsOn).isComplete(for: item))
        #expect(server.fetchCount == count + 1)
        server.offline = true
        clock.addTimeInterval(65)
        await second.refreshIfNeeded()
        #expect(server.fetchCount == count + 2 && second.loadFailed)
        #expect(second.day(item.id, on: item.startsOn).isComplete(for: item))
    }

    @Test func notesAndRemovalsAfterTheFirstFetchSurviveOfflineRestarts() async {
        var item = challenge
        item.tasks = [.init(kind: .journal, name: "Write")]
        let first = phone()
        await first.load(userId: user)
        let other = ChallengeStore(server: server, now: { now.addingTimeInterval(-10) })
        other.open(for: user)
        other.save(item)
        let removed = MockNote(occurredAt: today.adding(-1).date(), type: .general, content: .text(title: "Yesterday"))
        other.noteSaved(removed)
        await other.retry()
        #expect(other.day(item.id, on: today.adding(-1)).isComplete(for: item))
        server.offline = true
        let added = MockNote(occurredAt: now, type: .general, content: .text(title: "Today"))
        first.noteSaved(added)
        first.noteRemoved(removed)
        await first.retry()
        #expect(first.hasUnsent && first.loadFailed)
        first.resetForUserChange()
        server.offline = false
        let reopened = phone()
        await reopened.load(userId: user)
        #expect(!reopened.hasUnsent)
        await other.load(userId: user)
        #expect(other.day(item.id, on: today).entries[item.tasks[0].id]?.noteId == added.id)
        #expect(!other.day(item.id, on: today.adding(-1)).isComplete(for: item))
    }

    @Test func aFinishedDayStartsWithTheLastMarkPicked() {
        let store = phone()
        store.open(for: user)
        var item = challenge
        item.startsOn = today.adding(-2)
        store.save(item)
        let days = [today.adding(-2), today.adding(-1), today]
        store.markAllDone(challenge: item.id, on: days[0])
        store.markAllDone(challenge: item.id, on: days[1])
        store.setMark(.star, challenge: item.id, on: days[1])
        #expect(store.day(item.id, on: today).mark == .check)
        for task in item.tasks { store.setDone(true, task: task.id, challenge: item.id, on: today) }
        #expect(days.map { store.day(item.id, on: $0).mark } == [.check, .star, .star])
    }

    @Test func aQueuedNoteCannotReplaceALaterEditFromAnotherPhone() async {
        var item = challenge
        item.tasks = [.init(kind: .journal, name: "Write")]
        let first = phone()
        await first.load(userId: user)
        let id = UUID()
        func note(_ date: Date) -> MockNote { .init(id: id, occurredAt: date, type: .general, content: .text(title: "Moved")) }
        server.offline = true
        first.noteSaved(note(now))
        first.resetForUserChange()
        server.offline = false
        let other = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        other.open(for: user)
        other.save(item)
        other.noteSaved(note(today.adding(-1).date()))
        await other.retry()
        let reopened = phone()
        await reopened.load(userId: user)
        #expect(!reopened.day(item.id, on: today).isComplete(for: item))
        #expect(reopened.day(item.id, on: today.adding(-1)).isComplete(for: item))
    }

    @Test func aLaterColorChangeCannotUndoLeavingAndDecisionsKeepTheSettingsDate() async throws {
        let first = phone(), item = challenge
        first.save(item)
        await first.retry()
        let second = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        var stale = try #require(second.challenge(item.id))
        first.keepGoing(item.id)
        #expect(first.challenge(item.id)?.changedAt == stale.changedAt)
        first.leave(item.id)
        await first.retry()
        stale.color = .ocean
        second.save(stale)
        await second.retry()
        let reopened = phone()
        await reopened.load(userId: user)
        var seen = try #require(reopened.challenge(item.id))
        #expect(seen.leftAt == now && seen.color == .ocean && seen.keptGoing.count == 2)
        seen.hasSeenEnd = true
        reopened.save(seen)
        await reopened.retry()
        #expect(server.challenges[item.id]?.state.changedAt == seen.changedAt)
        stale.color = .forest
        second.save(stale)
        await second.retry()
        #expect(server.challenges[item.id]?.state.hasSeenEnd == true)
        #expect(server.challenges[item.id]?.state.leftAt == now)
    }

    @Test func lateLastDayNotesCanBeAddedEditedAndRemovedAfterFinishing() async {
        var item = challenge
        item.length = 2
        item.tasks = [.init(kind: .workout, name: "Move", amount: 30, unit: .minutes)]
        let first = phone()
        first.save(item)
        await first.retry()
        var note = MockNote(occurredAt: item.endsOn.date(), type: .workout, content: .text(title: "Yoga"),
                            workoutDurationSeconds: 2700)
        first.noteSaved(note)
        await first.retry()
        let second = ChallengeStore(server: server, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        #expect(second.progress(item).daysDone == 1)
        let original = note
        note.workoutDurationSeconds = 2400
        second.noteSaved(note, replacing: original)
        await second.retry()
        let reopened = phone()
        await reopened.load(userId: user)
        #expect(reopened.day(item.id, on: item.endsOn).entries[item.tasks[0].id]?.amount == 40)
        second.noteRemoved(note)
        await second.retry()
        await reopened.load(userId: user)
        #expect(reopened.progress(item).daysDone == 0)
    }

    @Test func startingPageSurvivesRestartAndAnEditWithoutProgressHistory() async throws {
        var item = challenge
        item.tasks = [.init(kind: .read, name: "Read", amount: 10, unit: .pages)]
        let previous = LookBackNote(occurredAt: item.startsOn.adding(-1).date(), type: .book, title: "Dune",
                                    details: NoteDetails(pagesRead: 84))
        var history: [LookBackNote] = []
        let first = ChallengeStore(server: server, files: files, bookHistory: { history }, now: { now })
        first.open(for: user)
        first.save(item)
        let note = MockNote(occurredAt: now, type: .book, content: .text(title: "Dune"), details: NoteDetails(pagesRead: 96))
        first.noteSaved(note)
        await first.retry()
        let key = first.day(item.id, on: today).id, task = item.tasks[0].id
        #expect(first.day(item.id, on: today).entries[task]?.amount == nil)
        history = [previous]
        first.bookHistoryLoaded()
        await first.retry()
        let version = try #require(server.days[key]?.updated_at)
        let reopened = phone()
        #expect(await reopened.loadLatest())
        #expect(reopened.day(item.id, on: today).entries[task]?.amount == 12)
        #expect(!reopened.hasUnsent && server.days[key]?.updated_at == version)
        let other = ChallengeStore(server: server, now: { now.addingTimeInterval(30) })
        await other.load(userId: user)
        var corrected = note
        corrected.details?.pagesRead = 101
        other.noteSaved(corrected, replacing: note)
        await other.retry()
        await reopened.load(userId: user)
        #expect(reopened.day(item.id, on: today).entries[task]?.amount == 17)
        #expect(!reopened.hasUnsent)
    }

    @Test func newerChoicesSurviveRestartAndUnrelatedEditsOnAnOlderPhone() async throws {
        var item = challenge
        item.tasks[0].unit = .liters
        let first = phone()
        first.save(item)
        first.markAllDone(challenge: item.id, on: today)
        first.setMark(.heart, challenge: item.id, on: today)
        await first.retry()
        let key = first.day(item.id, on: today).id
        // Simulate the strings a newer app wrote, including a task unit we can't measure.
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        func json<T: Encodable>(_ value: T) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: encoder.encode(value)) as? [String: Any])
        }
        var state = try json(item)
        var tasks = try #require(state["tasks"] as? [[String: Any]])
        tasks[0]["unit"] = "cups"
        tasks[1]["kind"] = "paint"
        state["tasks"] = tasks
        state["color"] = "coral"
        state["missRule"] = "skip"
        var day = try json(first.day(item.id, on: today))
        day["mark"] = "flower"
        day["removedPhotos"] = nil
        let remote = try decoder.decode(Challenge.self, from: JSONSerialization.data(withJSONObject: state))
        let marked = try decoder.decode(ChallengeDay.self, from: JSONSerialization.data(withJSONObject: day))
        server.challenges[item.id] = .init(state: remote, updated_at: "2")
        server.days[key] = .init(state: marked, updated_at: "2")
        let cache = ChallengeFiles(root: nil)
        let second = ChallengeStore(server: server, files: cache, now: { now.addingTimeInterval(60) })
        await second.load(userId: user)
        let reopened = ChallengeStore(server: server, files: cache, now: { now.addingTimeInterval(90) })
        reopened.open(for: user)
        var edit = try #require(reopened.challenge(item.id))
        #expect(edit.tasks[0].unit == nil && edit.tasks[1].kind == .other && edit.color == .pink && edit.missRule == .ask)
        #expect(reopened.day(item.id, on: today).mark == .check)
        #expect(reopened.day(item.id, on: today).isComplete(for: edit))
        edit.name = "Updated"
        // A form may write its displayed defaults back along with the new name.
        edit.tasks[0].unit = nil
        edit.tasks[1].kind = .other
        edit.color = .pink
        edit.missRule = .ask
        reopened.save(edit)
        reopened.setDone(false, task: item.tasks[0].id, challenge: item.id, on: today)
        await reopened.retry()
        let sent = try json(#require(server.challenges[item.id]?.state))
        let sentTasks = try #require(sent["tasks"] as? [[String: Any]])
        #expect(sent["name"] as? String == "Updated" && sent["color"] as? String == "coral")
        #expect(sent["missRule"] as? String == "skip")
        #expect(sentTasks[0]["unit"] as? String == "cups" && sentTasks[1]["kind"] as? String == "paint")
        let sentDay = try #require(server.days[key]?.state)
        #expect(!sentDay.isDone(item.tasks[0].id))
        #expect(try json(sentDay)["mark"] as? String == "flower")
    }

    @Test func badRowsLeaveOtherChallengesAndCachedChecksAlone() async throws {
        let good = challenge, damaged = challenge, yesterday = today.adding(-1)
        let first = phone()
        first.save(damaged)
        first.markAllDone(challenge: damaged.id, on: damaged.startsOn)
        await first.retry()
        var config = PostgrestClient.Configuration(url: URL(string: "https://challenges.test")!, logger: nil)
        let state = try JSONSerialization.jsonObject(with: config.encoder.encode(good))
        let list = try JSONSerialization.data(withJSONObject: [
            ["id": good.id.uuidString, "state": state],
            ["id": damaged.id.uuidString, "state": ["id": damaged.id.uuidString]]
        ])
        let days = try JSONSerialization.data(withJSONObject: [
            ["challenge_id": good.id.uuidString, "day": yesterday.string, "state": ["entries": "unreadable"]]
        ])
        config.fetch = { request in
            let url = try #require(request.url)
            let data = url.path.hasSuffix("/challenges") ? list : days
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let repository = ChallengeRepository(database: PostgrestClient(configuration: config))
        let second = ChallengeStore(server: repository, files: files, now: { now })
        await second.load(userId: user)
        #expect(second.challenge(good.id) == good)
        #expect(second.day(damaged.id, on: damaged.startsOn).isComplete(for: damaged))
        #expect(second.missedDay(good) == nil && second.missedDay(damaged) == nil)
        #expect(second.hasLoaded && second.loadFailed)
        let reopened = ChallengeStore(files: files, now: { now })
        reopened.open(for: user)
        #expect(reopened.missedDay(good) == nil && reopened.challenge(damaged.id) != nil)
        reopened.startOver(good.id)
        #expect(reopened.challenge(good.id)?.earlierTries.isEmpty == true)
    }

    @Test func aBrokenLocalDayDoesNotCostAnotherChallengesUnsentWork() async throws {
        let first = phone(), bad = challenge, good = challenge
        server.offline = true
        first.save(bad)
        first.save(good)
        first.markAllDone(challenge: bad.id, on: today)
        first.markAllDone(challenge: good.id, on: today)
        await first.retry()
        let bytes = try #require(files.read("state.plist", userId: user))
        var state = try #require(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        // Swift encodes dictionaries keyed by UUID or CalendarDay as alternating keys and values.
        var groups = try #require(state["days"] as? [Any])
        let index = try #require(groups.firstIndex { ($0 as? String) == bad.id.uuidString })
        var rows = try #require(groups[index + 1] as? [Any])
        rows[1] = "bad day"
        groups[index + 1] = rows
        state["days"] = groups
        let damaged = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
        try files.write(damaged, named: "state.plist", userId: user)
        let recovered = phone()
        #expect(recovered.day(good.id, on: today).isComplete(for: good))
        #expect(recovered.missedDay(bad) == nil)
        let reopened = phone()
        #expect(reopened.day(good.id, on: today).isComplete(for: good))
        server.offline = false
        await reopened.retry()
        let other = ChallengeStore(server: server, now: { now })
        await other.load(userId: user)
        #expect(other.day(good.id, on: today).isComplete(for: good))
        #expect(server.days.count == 1)
    }

    /// Coming back without a connection used to read as "All done" and close the question.
    @Test func anOpenMissedDayQuestionStaysThroughAFailedFetch() async {
        var clock = now, item = challenge
        item.startsOn = today.adding(-1)
        item.missRule = .ask
        let store = ChallengeStore(server: server, now: { clock })
        await store.load(userId: user)
        store.save(item)
        await store.retry()
        await store.refreshIfNeeded()
        var page = ChallengeDayPresentation()
        page.previous = ChallengeCheck(store.day(item.id, on: today), for: item)
        page.review(item.id, day: today, checksMisses: true, in: store)
        #expect(page.sheet?.id == "missed")
        server.offline = true
        clock.addTimeInterval(65)
        await store.refreshIfNeeded()
        #expect(store.loadFailed && !store.knowsMissedDays && item.missingTasks(in: store).count == 0)
        #expect(item.missingTasks(in: store, evenIfUpdating: true).days == [item.startsOn])
        page.review(item.id, day: today, checksMisses: true, in: store)
        #expect(page.sheet?.id == "missed")
        // Swiped away. The same question doesn't come back when the connection does.
        page.closed()
        page.review(item.id, day: today, checksMisses: true, in: store)
        server.offline = false
        clock.addTimeInterval(65)
        await store.refreshIfNeeded()
        #expect(store.knowsMissedDays)
        page.review(item.id, day: today, checksMisses: true, in: store)
        #expect(page.sheet == nil)
    }

    @Test func signingOutKeepsAFileThatCouldNotBeRead() throws {
        try files.write(Data("broken".utf8), named: "state.plist", userId: user)
        try files.write(Data("picture".utf8), named: "waiting.jpg", userId: user)
        let store = phone()
        #expect(!store.hasUnsent)
        store.resetForUserChange()
        #expect(files.contains("waiting.jpg", userId: user) && files.hasSetAside(user))
        phone().erase(userId: user)
        #expect(!files.contains("waiting.jpg", userId: user) && !files.hasSetAside(user))
    }

    /// Storage may have the files even when the answer never came back.
    @Test func removingAPhotoThatLooksUnsentStillDeletesItsFiles() async throws {
        let storage = StubStorage(), item = challenge
        let store = phone(media: storage)
        store.save(item)
        await store.retry()
        server.offline = true
        try await store.addPhoto(.image(image), challenge: item.id, on: today)
        let photo = try #require(store.day(item.id, on: today).photos.first)
        #expect(photo.full == nil)
        store.removePhoto(photo.id, challenge: item.id, on: today)
        server.offline = false
        await store.retry()
        let start = user.uuidString.lowercased() + "/challenge-" + photo.id.uuidString.lowercased()
        #expect(Set(storage.deletedPaths).count == 2 && storage.deletedPaths.allSatisfy { $0.hasPrefix(start) })
        #expect(!store.hasUnsent)
    }

    @Test func unreadableStateIsSetAsideBeforeNewEdits() throws {
        try files.write(Data("broken".utf8), named: "state.plist", userId: user)
        let store = phone()
        #expect(!files.contains("state.plist", userId: user))
        let item = challenge
        store.save(item)
        #expect(phone().challenge(item.id)?.name == item.name)
    }

    @Test func aHalfLoadIsNotALoadAndKeepsWhatWasHere() async {
        let item = challenge
        let first = phone()
        first.save(item)
        first.markAllDone(challenge: item.id, on: today)
        for _ in 0..<1000 {
            let other = challenge
            server.challenges[other.id] = .init(state: other, updated_at: "1")
            let day = ChallengeDay(challengeId: other.id, day: today)
            server.days[day.id] = .init(state: day, updated_at: "1")
        }
        await first.retry()
        // Every day is on the server, and only the first page arrives.
        server.failsSecondDayPage = true
        first.setMark(.heart, challenge: item.id, on: today)
        first.resetForUserChange()
        let next = phone()
        let failed = await next.loadLatest()
        #expect(!failed && next.loadFailed && !next.hasLoaded)
        #expect(next.challenges.map(\.id) == [item.id] && next.day(item.id, on: today).isComplete(for: item))
        server.failsSecondDayPage = false
        let worked = await next.loadLatest()
        #expect(worked && !next.loadFailed && next.hasLoaded)
        #expect(next.challenges.allSatisfy { next.allDays($0.id).count == 1 } && next.challenges.count == 1001)
        server.failsSecondDayPage = true
        let again = await next.loadLatest()
        #expect(!again && next.loadFailed && next.challenges.count == 1001)
    }

    @Test func eachTableLoadsPastOneThousandRows() async {
        for _ in 0..<1001 {
            let item = challenge
            server.challenges[item.id] = .init(state: item, updated_at: "1")
            let day = ChallengeDay(challengeId: item.id, day: today)
            server.days[day.id] = .init(state: day, updated_at: "1")
        }
        let store = phone()
        await store.load(userId: user)
        #expect(server.challengePages == [0...999, 1000...1999])
        #expect(server.dayPages == server.challengePages)
        #expect(store.challenges.count == 1001)
        #expect(store.challenges.allSatisfy { store.allDays($0.id).count == 1 })
    }

    private var image: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 12, height: 16)).jpegData(withCompressionQuality: 0.9) {
            UIColor.blue.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 12, height: 16))
        }
    }

    @Test func offlineDeletionSurvivesRestartAndALostReplyWithoutTouchingAnotherChallenge() async throws {
        let storage = StubStorage(), item = challenge, kept = challenge
        let first = phone(media: storage)
        first.save(item)
        first.save(kept)
        try await first.addPhoto(.image(image), challenge: item.id, on: today)
        try await first.addPhoto(.image(image), challenge: kept.id, on: today)
        await first.retry()
        let local = try #require(first.day(item.id, on: today).photos.first)
        let untouched = first.day(kept.id, on: today)
        let other = ChallengeStore(server: server, media: storage, now: { now })
        await other.load(userId: user)
        try await other.addPhoto(.image(image), challenge: item.id, on: today.adding(-1))
        await other.retry()
        let remote = try #require(other.day(item.id, on: today.adding(-1)).photos.first)
        #expect(first.allDays(item.id).count == 1)
        // One pair of refs is known only here, the other only on the server.
        server.days[first.day(item.id, on: today).id] = nil

        server.offline = true
        first.opened = item.id
        first.setMark(.heart, challenge: item.id, on: today)
        first.delete(item.id)
        first.save(item)
        await first.retry()
        #expect(first.hasUnsent && first.opened == nil && first.challenge(item.id) == nil)
        #expect(first.allDays(item.id).isEmpty && first.day(kept.id, on: today) == untouched)
        let bytes = await first.imageData(local, thumbnail: false)
        #expect(bytes == nil && storage.deletedPaths.isEmpty)
        first.resetForUserChange()

        server.offline = false
        server.loseDeleteReply = true
        let next = phone(media: storage)
        await next.retry()
        #expect(server.challenges[item.id]?.state.deletedAt != nil && next.hasUnsent)
        #expect(server.days.count == 1 && storage.deletedPaths.isEmpty)
        next.resetForUserChange()

        server.loseDeleteReply = false
        let storageOffline = phone(media: PhotoStorage())
        await storageOffline.retry()
        #expect(storageOffline.hasUnsent)
        storageOffline.resetForUserChange()
        let last = phone(media: storage)
        await last.retry()
        let paths = [local.full, local.thumbnail, remote.full, remote.thumbnail].compactMap { $0?.path }
        #expect(paths.count == 4 && storage.deletedPaths == Set(paths))
        #expect(!last.hasUnsent && last.allDays(item.id).isEmpty)
        #expect(server.days[untouched.id]?.state == untouched && server.challenges[kept.id]?.state.deletedAt == nil)
    }

    @Test func waitingDaysCannotBringBackADeletedChallenge() async {
        let first = phone(), item = challenge
        first.save(item)
        await first.retry()
        let other = ChallengeStore(server: server, now: { now })
        await other.load(userId: user)
        server.offline = true
        other.markAllDone(challenge: item.id, on: today)
        await other.retry()
        let pending = other.day(item.id, on: today)
        #expect(other.hasUnsent && pending.isComplete(for: item))
        server.offline = false
        first.delete(item.id)
        await first.retry()
        server.beforeDayWrite = { Issue.record("A deleted challenge must never send a waiting day.") }
        await other.retry()
        #expect(!other.hasUnsent && other.challenge(item.id) == nil && other.allDays(item.id).isEmpty)
        #expect(server.days.isEmpty)
        // A late row from an older app is cleaned up on the next load.
        server.days[pending.id] = .init(state: pending, updated_at: "late")
        await other.load(userId: user)
        #expect(server.days.isEmpty && other.allDays(item.id).isEmpty && !other.hasUnsent)
    }

    @Test func checksArriveBeforePhotosAndOnlyThePhoneWithTheFileRetries() async throws {
        let item = challenge, storage = PhotoStorage()
        let first = phone(media: storage)
        first.save(item)
        first.setDone(true, task: item.tasks[0].id, challenge: item.id, on: today)
        try await first.addPhoto(.image(image), challenge: item.id, on: today)
        await first.retry()
        let sent = try #require(server.days.values.first?.state)
        let waiting = try #require(sent.photos.first)
        #expect(first.hasUnsent && sent.isComplete(for: item))
        #expect(waiting.full == nil && waiting.thumbnail == nil)

        let other = ChallengeStore(server: server, media: StubStorage(), now: { now })
        await other.load(userId: user)
        other.setMark(.heart, challenge: item.id, on: today)
        await other.retry()
        #expect(!other.hasUnsent && server.days[sent.id]?.state.mark == .heart)
        #expect(other.day(item.id, on: today).isComplete(for: item))

        let storageForRemoval = StubStorage()
        let stale = ChallengeStore(server: server, media: storageForRemoval, now: { now })
        await stale.load(userId: user)
        storage.reconnect()
        await first.retry()
        await other.load(userId: user)
        let photo = try #require(other.day(item.id, on: today).photos.first)
        #expect(!first.hasUnsent && !other.hasUnsent && photo.id == waiting.id)
        #expect(photo.full != nil && photo.thumbnail != nil && first.day(item.id, on: today).mark == .heart)

        // This copy still has the photo without its refs.
        stale.removePhoto(waiting.id, challenge: item.id, on: today)
        await stale.retry()
        #expect(server.days[sent.id]?.state.isDone(item.tasks[1].id) == false)
        let sentPaths = [photo.full, photo.thumbnail].compactMap { $0?.path }
        #expect(Set(storageForRemoval.deletedPaths).isSuperset(of: sentPaths) && !stale.hasUnsent)
    }

    @Test func photoQueueReopensAndRemovalDoesNotUndoAManualCheck() async throws {
        let item = challenge, task = item.tasks[1].id
        let first = phone()
        server.offline = true
        first.save(item)
        try await first.addPhoto(.image(image), challenge: item.id, on: today)
        await first.retry()
        #expect(first.day(item.id, on: today).isDone(task))
        first.resetForUserChange()
        let storage = StubStorage()
        var next = phone(media: storage)
        let pending = try #require(next.day(item.id, on: today).photos.first)
        #expect(pending.full == nil)
        let local = await next.imageData(pending, thumbnail: true)
        #expect(local != nil)
        server.offline = false
        // The files arrived, then the write that points to them failed.
        server.beforeDayWrite = { server.beforeDayWrite = { server.offline = true } }
        await next.load(userId: user)
        #expect(next.hasUnsent && storage.uploads == 2)
        #expect(server.days.values.first?.state.photos.first == pending)
        next.resetForUserChange()
        next = phone(media: storage)
        server.offline = false
        await next.retry()
        let sent = try #require(server.days.values.first?.state.photos.first)
        #expect(sent.full != nil && sent.thumbnail != nil && storage.uploads == 2)
        next.removePhoto(sent.id, challenge: item.id, on: today)
        #expect(!next.day(item.id, on: today).isDone(task))
        await next.retry()
        #expect(storage.deletedPaths.count == 2)
        #expect(server.days.values.first?.state.photos.isEmpty == true)
        let gone = await next.imageData(sent, thumbnail: false)
        #expect(gone == nil)
        next.setDone(true, task: task, challenge: item.id, on: today)
        try await next.addPhoto(.image(image), challenge: item.id, on: today)
        let another = try #require(next.day(item.id, on: today).photos.first)
        next.removePhoto(another.id, challenge: item.id, on: today)
        await next.retry()
        #expect(next.day(item.id, on: today).isDone(task))
    }
}

@MainActor
struct ChallengeRepositoryTests {
    @Test func updatesUseTheExactServerVersionAndSendTheOwnerAndState() async throws {
        let server = StubServer(), user = UUID(), version = "2027-01-02T04:05:06.123456+00:00"
        let item = Challenge(name: "Walk", length: 30, tasks: [.init(kind: .walk, name: "Walk")])
        let id = item.id.uuidString
        // StubServer logs the body and path only. Check the query on its way to the stub.
        var config = server.client.schema("public").configuration
        let fetch = config.fetch
        config.fetch = { request in
            let url = try #require(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if request.httpMethod == "PATCH" {
                #expect(query.contains(URLQueryItem(name: "updated_at", value: "eq.\(version)")))
            } else {
                #expect(url.path.hasSuffix("/challenge_days"))
                #expect(query.contains(URLQueryItem(name: "challenge_id", value: "eq.\(id)")))
            }
            #expect(query.contains(URLQueryItem(name: "user_id", value: "eq.\(user.uuidString)")))
            return try await fetch(request)
        }
        let repository = ChallengeRepository(database: PostgrestClient(configuration: config))
        var day = ChallengeDay(challengeId: item.id, day: item.startsOn)
        day.mark = .star
        // These tables return 404 after the stub records the requests.
        _ = try? await repository.days(for: item.id, userId: user, range: 0...999)
        try? await repository.deleteDays(for: item.id, userId: user)
        #expect(server.requests.map(\.method) == ["GET", "DELETE"])
        _ = try? await repository.save(item, userId: user, replacing: version)
        _ = try? await repository.save(day, userId: user, replacing: version)
        for table in ["challenges", "challenge_days"] {
            let sent = try #require(server.requests.last { $0.path.hasSuffix("/" + table) })
            #expect(sent.method == "PATCH" && sent.json["user_id"] as? String == user.uuidString)
            let state = try #require(sent.json["state"] as? [String: Any])
            if table == "challenges" {
                #expect(state["name"] as? String == item.name)
            } else {
                #expect(state["mark"] as? String == "star" && sent.json["day"] as? String == day.day.string)
            }
        }
    }
}
