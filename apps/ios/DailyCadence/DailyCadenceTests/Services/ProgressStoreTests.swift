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
}
