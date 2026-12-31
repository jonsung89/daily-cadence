import Foundation
import Testing
@testable import DailyCadence

/// Last time's numbers and repeating a workout.
@MainActor
struct WorkoutHistoryTests {
    private let squat = UUID(), bench = UUID()
    private let day: TimeInterval = 86_400

    private func workout(_ title: String, daysAgo: Double, _ entries: [WorkoutEntry]) -> MockNote {
        MockNote(occurredAt: .now - daysAgo * day, type: .workout, content: .text(title: title), workoutEntries: entries)
    }
    private func entry(_ id: UUID?, _ name: String, _ sets: [(Double, Int)]) -> WorkoutEntry {
        WorkoutEntry(exerciseId: id, name: name, sets: sets.map { WorkoutSet(reps: $0.1, weightKg: $0.0) })
    }

    @Test func lastTimeIsTheNewestSessionThatHadSets() throws {
        let history = WorkoutHistory(notes: [
            workout("Old", daysAgo: 9, [entry(squat, "Squat", [(100, 5), (110, 3)])]),
            workout("Planned, not done", daysAgo: 1, [entry(squat, "Squat", [])]),
            workout("Recent", daysAgo: 3, [entry(squat, "Squat", [(90, 8), (120, 2), (100, 5)])]),
            workout("Not yet", daysAgo: -2, [entry(squat, "Squat", [(500, 1)])]),
        ], before: .now)
        let last = try #require(history.lastSessions[squat])
        #expect(last.sets.map(\.weightKg) == [90, 120, 100])
        #expect(last.topSet?.weightKg == 120)
    }

    @Test func anOldWorkoutIsComparedWithTheOneBeforeIt() {
        let first = workout("First", daysAgo: 20, [entry(squat, "Squat", [(80, 5)])])
        let edited = workout("Edited", daysAgo: 10, [entry(squat, "Squat", [(90, 5)])])
        let later = workout("Later", daysAgo: 1, [entry(squat, "Squat", [(100, 5)])])
        let history = WorkoutHistory(notes: [later, edited, first], before: edited.occurredAt!, excluding: edited.id)
        #expect(history.lastSessions[squat]?.sets.first?.weightKg == 80)
    }

    @Test func theSameWorkoutIsListedOnce() {
        let history = WorkoutHistory(notes: [
            workout("Leg day", daysAgo: 8, [entry(squat, "Squat", [(100, 5)])]),
            workout("Leg day 2", daysAgo: 1, [entry(squat, "squat ", [(105, 5)])]),
            workout("Push", daysAgo: 4, [entry(bench, "Bench", [(60, 5)])]),
        ], before: .now)
        #expect(history.workouts.map(\.timelineTitle) == ["Leg day 2", "Push"])
    }

    @Test func repeatingLogsNothingUntilTheUserDoesIt() throws {
        let past = workout("Leg day", daysAgo: 7, [entry(squat, "Squat", [(100, 5), (100, 5)]), entry(bench, "Bench", [])])
        let draft = NoteDraftStore()
        draft.applyPreset(.workout())
        draft.repeatWorkout(past)
        #expect(draft.title == "Leg day")
        #expect(draft.workoutEntries.map(\.sets.count) == [2, 1])
        #expect(Set(draft.workoutEntries.map(\.id)).isDisjoint(with: past.workoutEntries.map(\.id)))

        let done = draft.workoutEntries[0]
        draft.updateSet(entryId: done.id, setId: done.sets[0].id) { $0 = $0.filled(from: past.workoutEntries[0].sets[0]) }
        let note = try #require(draft.makeNote(defaultDate: .now))
        #expect(note.workoutEntries.map(\.sets.count) == [1, 0], "A set that wasn't done isn't logged")
        #expect(note.workoutEntries[0].sets[0].weightKg == 100 && note.workoutEntries[0].exerciseId == squat)
    }

    @Test func repeatingKeepsATitleTheUserChose() {
        let draft = NoteDraftStore()
        draft.title = "Garage session"
        draft.repeatWorkout(workout("Leg day", daysAgo: 7, [entry(squat, "Squat", [])]))
        #expect(draft.title == "Garage session")
    }

    @Test func lastTimesNumbersOnlyFillGaps() {
        let last = WorkoutSet(reps: 5, weightKg: 100, durationSeconds: 60)
        let typed = WorkoutSet(reps: 8)
        let filled = typed.filled(from: last.showing(cardio: false))
        #expect(filled.reps == 8 && filled.weightKg == 100 && filled.id == typed.id)
        #expect(filled.durationSeconds == nil, "Not on screen, so not filled in unseen")
    }

    @Test func aWholeExerciseTakesLastTimesSetsAsNewOnes() {
        let draft = NoteDraftStore()
        draft.workoutEntries = [entry(squat, "Squat", [])]
        let last = [WorkoutSet(reps: 5, weightKg: 100), WorkoutSet(reps: 3, weightKg: 110)]
        draft.useSets(last, entryId: draft.workoutEntries[0].id)
        let sets = draft.workoutEntries[0].sets
        #expect(sets.map(\.weightKg) == [100, 110] && Set(sets.map(\.id)).isDisjoint(with: last.map(\.id)))
        draft.duplicateSet(entryId: draft.workoutEntries[0].id, setId: sets[0].id)
        #expect(draft.workoutEntries[0].sets.map(\.weightKg) == [100, 100, 110])
    }
}

/// Adding exercises without a connection, with only the network replaced.
@MainActor
struct OfflineExerciseTests {
    private let server = StubServer()
    private let userId = UUID()
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func makeStore(relink: @escaping (UUID, UUID) -> Void = { _, _ in }) -> ExerciseStore {
        ExerciseStore(repository: ExerciseRepository(client: server.client), root: root, relink: relink)
    }

    @Test func anExerciseAddedOfflineIsSentAfterARelaunch() async throws {
        server.isOffline = true
        let store = makeStore()
        await store.load(userId: userId)
        #expect(store.loadFailed)
        let added = store.add(name: " Zercher Squat ", muscleGroups: [.legs])
        #expect(store.search("zercher", group: .legs) == [added])
        #expect(store.add(name: "zercher squat", muscleGroups: []).id == added.id, "One per name")

        let reopened = makeStore()
        reopened.open(for: userId)
        #expect(reopened.exercises.map(\.name) == ["Zercher Squat"])
        await reopened.sendUnsent()
        #expect(!reopened.unsentIds.isEmpty)
        server.isOffline = false
        try await waitUntil {
            Task { await reopened.sendUnsent() }
            return reopened.unsentIds.isEmpty
        }
        #expect(server.exercises.map { ($0["id"] as? String)?.lowercased() } == [added.id.uuidString.lowercased()])
        await reopened.load(userId: userId)
        #expect(reopened.exercises.map(\.id) == [added.id])
    }

    @Test func anExerciseFromLongAgoIsStillFound() async throws {
        let squat = UUID(), row = UUID(), press = UUID()
        server.addSets(450, of: squat, kg: 100, at: "2026-12-01T10:00:00Z")
        server.addSets(420, of: row, kg: 60, at: "2026-06-01T10:00:00Z")
        server.addSets(3, of: press, kg: 40, at: "2026-02-01T10:00:00Z")
        let store = makeStore()
        await store.load(userId: userId)
        #expect(store.lastLogged.mapValues(\.weightKg) == [squat: 100, row: 60, press: 40])
        #expect(server.requests.count { $0.path.hasSuffix("/workout_sets") } == 3)
    }

    @Test func aLostReplyDoesNotAddItTwice() async throws {
        let store = makeStore()
        store.open(for: userId)
        server.dropRepliesToWrites = true
        let added = store.add(name: "Sled Push", muscleGroups: [])
        try await waitUntil { server.exercises.count == 1 }
        server.dropRepliesToWrites = false
        try await waitUntil {
            Task { await store.sendUnsent() }
            return store.unsentIds.isEmpty
        }
        #expect(store.exercises.map(\.id) == [added.id] && server.exercises.count == 1)
    }

    @Test func anExerciseTheServerAlreadyHadKeepsItsHistory() async throws {
        let existing = UUID()
        server.addExercise(existing, "Back Squat")
        server.isOffline = true
        let timeline = TimelineStore(
            initialNotes: [], outbox: NoteOutbox(root: nil), library: LibraryStore(root: nil)
        ) { nil }
        let store = makeStore { timeline.relinkExercise(from: $0, to: $1) }
        await store.load(userId: userId)
        let added = store.add(name: "back squat", muscleGroups: [.legs])
        let note = MockNote(
            occurredAt: .now, type: .workout, content: .text(title: "Legs"),
            workoutEntries: [WorkoutEntry(exerciseId: added.id, name: added.name, sets: [WorkoutSet(reps: 5, weightKg: 100)])]
        )
        timeline.add(note)

        server.isOffline = false
        await store.load(userId: userId)
        #expect(store.exercises.map(\.id) == [existing] && store.unsentIds.isEmpty)
        #expect(timeline.notes.first?.workoutEntries.first?.exerciseId == existing)
        #expect(timeline.notes.first?.workoutEntries.first?.sets.first?.weightKg == 100)
        #expect(store.withCurrentIds(note).workoutEntries.first?.exerciseId == existing, "A workout still open")
    }

    @Test func signingOutKeepsOnlyWhatWasNotSent() async throws {
        server.addExercise(UUID(), "Bench Press")
        let store = makeStore()
        await store.load(userId: userId)
        server.isOffline = true
        store.add(name: "Atlas Stone", muscleGroups: [])
        store.resetForUserChange()
        #expect(store.exercises.isEmpty)

        store.open(for: UUID())
        #expect(store.exercises.isEmpty && store.unsentIds.isEmpty, "Not the next person's")
        store.open(for: userId)
        #expect(store.exercises.map(\.name) == ["Atlas Stone"])
        store.open(for: UUID())
        #expect(store.exercises.isEmpty, "Nor after switching without signing out")
        store.erase(userId: userId)
        let reopened = makeStore()
        reopened.open(for: userId)
        #expect(reopened.exercises.isEmpty)
    }

    @Test func commonExercisesAreOfferedUntilTheyAreTheUsersOwn() {
        let store = makeStore()
        store.open(for: userId)
        #expect(store.suggestions("pull up", group: nil).map(\.name) == ["Pull-Up"])
        #expect(!store.canCreate("bench press") && store.canCreate("Zercher Squat"))
        #expect(!store.canCreate(String(repeating: "a", count: 81)), "The server would refuse it")
        server.isOffline = true
        let common = store.suggestions("pull up", group: nil)[0]
        let own = store.add(name: common.name, muscleGroups: common.muscleGroups)
        #expect(own.id != common.id)
        #expect(store.suggestions("pull up", group: nil).isEmpty)
        #expect(Set(StarterExercises.all.map { Exercise.canonicalName($0.name) }).count == StarterExercises.all.count)
    }
}
