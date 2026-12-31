import Foundation
import Testing
@testable import DailyCadence

/// Dragging cards on the Board, from the move to the server and back. The
/// real store, outbox and repository run here; only the network is replaced.
@MainActor
struct CardOrderTests {
    private let userId = UUID()

    private func makeStore(_ server: StubServer, outbox: NoteOutbox? = nil) -> TimelineStore {
        let storage = StubStorage()
        let repository = NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
        return TimelineStore(
            initialNotes: [], repository: repository, outbox: outbox ?? NoteOutbox(root: nil),
            library: LibraryStore(repository: repository)
        ) { [userId] in userId }
    }

    /// Notes an hour apart from midnight today, titled a, b, c, …
    private func makeNotes(_ count: Int) -> [MockNote] {
        let start = Calendar.current.startOfDay(for: .now)
        return (0..<count).map { index in
            MockNote(
                occurredAt: start.addingTimeInterval(Double(index) * 3600), type: .general,
                content: .text(title: String(Character(UnicodeScalar(UInt8(97 + index)))))
            )
        }
    }

    private func order(_ notes: [MockNote]) -> String {
        CardOrder.sorted(notes).map(\.timelineTitle).joined()
    }

    private func positionWrites(_ server: StubServer) -> Int {
        server.requests.filter { $0.isNoteWrite && $0.json.keys.contains("position") }.count
    }

    // MARK: - Moving

    @Test(arguments: [
        (3, 2, 0, "cab"),   // back: lands before the target
        (3, 0, 1, "bac"),   // forward: lands after it
        (4, 0, 2, "bcad"),
        (4, 1, 3, "acdb"),
    ])
    func aMovedCardTakesTheTargetsSlot(count: Int, from: Int, to: Int, expected: String) {
        let store = makeStore(StubServer())
        let notes = makeNotes(count)
        for note in notes { store.add(note) }
        store.moveCard(notes[from].id, onto: notes[to].id)
        #expect(order(store.notes) == expected)
        #expect(store.notes.map(\.timelineTitle) == notes.map(\.timelineTitle), "Timeline stays in order of time")
    }

    @Test func droppingOnItselfOrAnUnknownCardChangesNothing() {
        let store = makeStore(StubServer())
        let notes = makeNotes(2)
        for note in notes { store.add(note) }
        store.moveCard(notes[0].id, onto: notes[0].id)
        store.moveCard(notes[0].id, onto: UUID())
        store.moveCard(UUID(), onto: notes[0].id)
        #expect(store.notes.allSatisfy { $0.position == nil })
    }

    @Test func manyMovesIntoTheSameGapKeepWorking() {
        var notes = makeNotes(3)
        // Swapping the last two around keeps halving the gaps.
        var expected = notes.map(\.id)
        for _ in 0..<200 {
            let changed = CardOrder.move(expected[2], onto: expected[1], in: notes)
            for index in notes.indices { notes[index].position = changed[notes[index].id] ?? notes[index].position }
            expected.swapAt(1, 2)
            #expect(CardOrder.sorted(notes).map(\.id) == expected)
        }
    }

    @Test func equalPositionsFromTwoDevicesAreSortedOut() {
        var notes = makeNotes(4)
        for (index, position) in [1.0, 2, 2, 2].enumerated() { notes[index].position = position }
        let changed = CardOrder.move(notes[3].id, onto: notes[2].id, in: notes)
        for index in notes.indices { notes[index].position = changed[notes[index].id] ?? notes[index].position }
        #expect(order(notes) == "abdc")
    }

    // MARK: - Saving

    @Test func theOrderComesBackAfterARelaunch() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let notes = makeNotes(4)
        for note in notes { store.add(note) }
        try await server.settle(store)
        #expect(positionWrites(server) == 0)

        store.moveCard(notes[3].id, onto: notes[0].id)
        try await server.settle(store)
        #expect(positionWrites(server) == 4, "The first move gives every card a place")
        store.moveCard(notes[2].id, onto: notes[0].id)
        try await server.settle(store)
        #expect(positionWrites(server) == 5, "After that only the moved card is saved")

        let reopened = makeStore(server)
        await reopened.load(userId: userId)
        #expect(order(reopened.notes) == "dcab")
    }

    @Test func aMoveMadeOfflineSurvivesARelaunch() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = StubServer()
        let outbox = NoteOutbox(root: folder)
        let store = makeStore(server, outbox: outbox)
        let notes = makeNotes(3)
        for note in notes { store.add(note) }
        try await server.settle(store)

        server.isOffline = true
        store.moveCard(notes[2].id, onto: notes[0].id)
        try await waitUntil { store.unsavedNoteIds.count == 3 }
        outbox.flush()

        server.isOffline = false
        let reopened = makeStore(server, outbox: NoteOutbox(root: folder))
        await reopened.load(userId: userId)
        #expect(order(reopened.notes) == "cab")
        try await server.settle(reopened)

        let elsewhere = makeStore(server)
        await elsewhere.load(userId: userId)
        #expect(order(elsewhere.notes) == "cab")
    }

    @Test func resetClearsSavedPositionsOfThisDayOnly() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let today = store.selectedDate
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let notes = makeNotes(2)
        for note in notes { store.add(note) }
        store.moveCard(notes[1].id, onto: notes[0].id)

        store.selectDate(yesterday)
        let others = makeNotes(2).map { note in
            var note = note
            note.occurredAt = note.occurredAt.flatMap { Calendar.current.date(byAdding: .day, value: -1, to: $0) }
            return note
        }
        for note in others { store.add(note) }
        store.moveCard(others[1].id, onto: others[0].id)
        store.resetCardOrder()
        #expect(order(store.notes) == "ab" && store.notes.allSatisfy { $0.position == nil })
        store.selectDate(today)
        #expect(order(store.notes) == "ba")

        try await server.settle(store)
        for note in others { #expect(server.row(note.id)?["position"] is NSNull) }
        for note in notes { #expect(server.row(note.id)?["position"] is Double) }
    }

    @Test func editingANoteLeavesItsPlaceAlone() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let notes = makeNotes(2)
        for note in notes { store.add(note) }
        store.moveCard(notes[1].id, onto: notes[0].id)
        try await server.settle(store)
        let writes = positionWrites(server)

        var edited = try #require(store.findLoadedNote(by: notes[1].id))
        edited.content = .text(title: "z")
        store.update(edited)
        try await server.settle(store)
        #expect(positionWrites(server) == writes)
        #expect(order(store.notes) == "za")
    }

    // MARK: - Notes that come and go

    @Test func aNewCardGoesToTheEnd() {
        let store = makeStore(StubServer())
        let notes = makeNotes(3)
        store.add(notes[1])
        store.add(notes[2])
        store.moveCard(notes[2].id, onto: notes[1].id)
        store.add(notes[0])  // earlier in the day than both
        #expect(order(store.notes) == "cba")
        store.moveCard(notes[0].id, onto: notes[2].id)
        #expect(order(store.notes) == "acb")
    }

    @Test func aDeletedCardComesBackToItsPlaceUnlessTheOrderWasReset() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let notes = makeNotes(3)
        for note in notes { store.add(note) }
        store.moveCard(notes[2].id, onto: notes[0].id)
        try await server.settle(store)

        let deleted = try #require(store.findLoadedNote(by: notes[0].id))
        store.delete(noteId: deleted.id)
        #expect(order(store.notes) == "cb")
        store.restore(deleted)
        #expect(order(store.notes) == "cab")

        store.delete(noteId: deleted.id)
        store.resetCardOrder()
        store.restore(deleted)
        #expect(order(store.notes) == "abc")
        try await server.settle(store)
        for note in notes { #expect(server.row(note.id)?["position"] is NSNull) }
    }

    @Test func aNoteMovedToAnotherDayLosesItsPlace() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let notes = makeNotes(2)
        for note in notes { store.add(note) }
        store.moveCard(notes[1].id, onto: notes[0].id)
        try await server.settle(store)

        var moved = try #require(store.findLoadedNote(by: notes[1].id))
        moved.occurredAt = Calendar.current.date(byAdding: .day, value: 1, to: moved.occurredAt!)
        store.update(moved)
        try await server.settle(store)
        #expect(server.row(moved.id)?["position"] is NSNull)
        #expect(server.row(notes[0].id)?["position"] is Double)
    }

    @Test func copiesOfANoteStartWithoutAPlace() throws {
        var note = makeNotes(1)[0]
        note.repeatRule = RepeatRule(kind: .daily)
        note.position = 3
        #expect(try #require(note.nextOccurrence()).position == nil)

        let draft = NoteDraftStore()
        draft.populate(from: note)
        #expect(try #require(draft.makeNote(defaultDate: .now)).position == nil)
        #expect(draft.makeNote(from: note, defaultDate: .now)?.position == 3, "Editing isn't copying")
    }

    @Test func signingOutLeavesNoOrderBehind() {
        let store = makeStore(StubServer())
        let notes = makeNotes(2)
        for note in notes { store.add(note) }
        store.moveCard(notes[1].id, onto: notes[0].id)
        store.resetForUserChange()
        #expect(store.notes.isEmpty && store.notes(for: store.selectedDate).isEmpty)
    }

    // MARK: - Deleting

    @Test func deletingRemovesOnlyThatNote() {
        let notes = makeNotes(2)
        let store = makeStore(StubServer())
        for note in notes { store.add(note) }
        store.delete(noteId: UUID())  // never seen
        #expect(store.notes.count == 2)
        store.delete(noteId: notes[0].id)
        #expect(store.notes.map(\.id) == [notes[1].id])
    }
}
