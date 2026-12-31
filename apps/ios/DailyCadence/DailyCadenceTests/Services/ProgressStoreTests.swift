import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct ProgressStoreTests {
    @Test func theNextAccountLoadsWhileTheLastOneIsStillBusy() async {
        let first = UUID(), second = UUID()
        var waiting: CheckedContinuation<Void, Never>?
        var asked: [UUID] = []
        let store = ProgressStore(root: nil) { userId, _, _ in
            asked.append(userId)
            if userId == first { await withCheckedContinuation { waiting = $0 } }
            return ([.init(at: .now, type: userId == first ? .meal : .book)], [])
        }
        let old = Task { await store.load(userId: first) }
        while waiting == nil { await Task.yield() }
        store.resetForUserChange()
        await store.load(userId: second)
        #expect(asked == [first, second])
        #expect(store.hasLoaded && store.marks.map(\.type) == [.book])

        waiting?.resume()
        await old.value
        #expect(store.marks.map(\.type) == [.book])
    }

    @Test func aFailedHistoryCanBeAskedForAgain() async {
        var isOffline = true
        let store = ProgressStore(root: nil, fetchHistory: { _, _ in
            if isOffline { throw URLError(.notConnectedToInternet) }
            return []
        }, fetch: { _, _, _ in ([], []) })
        let squat = UUID(), userId = UUID()
        await store.load(userId: userId)
        await store.loadHistory(of: squat)
        #expect(store.failedHistory == [squat] && store.history[squat] == nil)

        // Refreshing Progress asks again, and so does Try again.
        var attempt = store.historyAttempt
        await store.load(userId: userId, force: true)
        #expect(store.failedHistory.isEmpty && store.historyAttempt != attempt)
        await store.loadHistory(of: squat)
        attempt = store.historyAttempt
        store.retryHistory(of: squat)
        #expect(store.failedHistory.isEmpty && store.historyAttempt != attempt)

        isOffline = false
        await store.loadHistory(of: squat)
        #expect(store.failedHistory.isEmpty && store.history[squat] == [])
    }

    private static func book(_ title: String, _ at: Date) -> LookBackNote {
        LookBackNote(occurredAt: at, type: .book, title: title, details: NoteDetails(bookStatus: .finished))
    }

    @Test func olderYearsAreFetchedOnceAndKept() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString), userId = UUID()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try #require(CalendarDay("2019-05-01")).date()
        var asked = 0, title = "First"
        func store() -> ProgressStore {
            ProgressStore(root: root, fetchOlder: { _, _, _ in
                asked += 1
                return [Self.book(title, old)]
            }, fetch: { _, _, _ in ([], [Self.book("New", .now)]) })
        }
        let first = store()
        await first.load(userId: userId)
        #expect(first.notes.map(\.title) == ["New", "First"] && asked == 1)

        // Another day, and the older years come from the phone.
        try await Task.sleep(for: .milliseconds(300))
        let second = store()
        await second.load(userId: userId)
        #expect(second.notes.map(\.title) == ["New", "First"] && asked == 1)

        // Something new doesn't touch them, a change to an old one does.
        second.markStale()
        second.noteChanged(on: [.now, nil])
        await second.load(userId: userId)
        #expect(asked == 1)
        title = "Renamed"
        second.markStale()
        second.noteChanged(on: [old])
        await second.load(userId: userId)
        #expect(second.notes.map(\.title) == ["New", "Renamed"] && asked == 2)
        await second.load(userId: userId, force: true)
        #expect(asked == 3)
    }

    /// An old book is changed from Library, before Progress is opened.
    @Test func anOldBookChangedBeforeProgressOpensIsFetchedAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = Date.now.addingTimeInterval(-4 * 366 * 86_400), userId = UUID()
        var title = "Old"
        func store() -> ProgressStore {
            ProgressStore(root: root, fetchOlder: { _, _, _ in [Self.book(title, old)] }, fetch: { _, _, _ in ([], []) })
        }
        await store().load(userId: userId)
        title = "Renamed"
        store().noteChanged(on: [old])
        // Started again since.
        let later = store()
        await later.load(userId: userId)
        #expect(later.notes.map(\.title) == ["Renamed"])
        title = "Changed elsewhere"
        let settled = store()
        await settled.load(userId: userId)
        #expect(settled.notes.map(\.title) == ["Renamed"], "Not asked for again every time")
    }

    @Test func aChangeWhileOlderYearsAreOnTheirWayIsFetchedNext() async {
        let old = Date.now.addingTimeInterval(-4 * 366 * 86_400), userId = UUID()
        var asked = 0
        var change: () -> Void = {}
        let store = ProgressStore(root: nil, fetchOlder: { _, _, _ in
            asked += 1
            if asked == 1 { change() }
            return []
        }, fetch: { _, _, _ in ([], []) })
        change = { store.noteChanged(on: [old]) }
        await store.load(userId: userId)
        store.markStale()
        await store.load(userId: userId)
        #expect(asked == 2)
        store.markStale()
        await store.load(userId: userId)
        #expect(asked == 2)
    }

    @Test func aFailedLookAtOlderYearsKeepsWhatIsThere() async {
        var isOffline = false
        let old = Date.now.addingTimeInterval(-4 * 366 * 86_400), userId = UUID()
        let store = ProgressStore(root: nil, fetchOlder: { _, _, _ in
            if isOffline { throw URLError(.notConnectedToInternet) }
            return [Self.book("Old", old)]
        }, fetch: { _, _, _ in ([], []) })
        await store.load(userId: userId)
        isOffline = true
        store.markStale()
        store.noteChanged(on: [old])
        await store.load(userId: userId)
        #expect(store.loadFailed && store.notes.map(\.title) == ["Old"])
    }
}
