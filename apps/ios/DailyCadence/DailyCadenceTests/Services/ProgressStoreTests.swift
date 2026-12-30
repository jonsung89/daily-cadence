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
}
