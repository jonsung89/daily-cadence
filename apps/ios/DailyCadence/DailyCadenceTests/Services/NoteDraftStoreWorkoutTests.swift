import Foundation
import Testing
@testable import DailyCadence

/// Coverage for `NoteDraftStore`'s workout-entry mutation helpers — the
/// write path behind every field in the editor's Exercises section.
@MainActor
struct NoteDraftStoreWorkoutTests {

    private func makeStore(withEntry: Bool = true) -> (NoteDraftStore, WorkoutEntry) {
        let store = NoteDraftStore()
        let entry = WorkoutEntry(
            exerciseId: UUID(),
            name: "Back Squat",
            sets: [WorkoutSet(reps: 5, weightKg: 100)]
        )
        if withEntry { store.workoutEntries = [entry] }
        return (store, entry)
    }

    @Test func addEntryAppendsWithStarterSet() {
        let store = NoteDraftStore()
        let exercise = Exercise(id: UUID(), name: "Deadlift", muscleGroups: [.back, .legs], createdAt: .now)
        store.addWorkoutEntry(exercise: exercise)

        #expect(store.workoutEntries.count == 1)
        #expect(store.workoutEntries[0].exerciseId == exercise.id)
        #expect(store.workoutEntries[0].name == "Deadlift")
        #expect(store.workoutEntries[0].sets.count == 1)
        #expect(store.workoutEntries[0].sets[0].isEmpty)
    }

    @Test func addSetCopiesLastSet() {
        let (store, entry) = makeStore()
        store.addSet(entryId: entry.id)

        let sets = store.workoutEntries[0].sets
        #expect(sets.count == 2)
        #expect(sets[1].reps == 5)
        #expect(sets[1].weightKg == 100)
        // Fresh identity — not the same set row.
        #expect(sets[1].id != sets[0].id)
    }

    @Test func addSetToEmptyEntryAddsBlank() {
        let store = NoteDraftStore()
        let entry = WorkoutEntry(name: "Plank", sets: [])
        store.workoutEntries = [entry]
        store.addSet(entryId: entry.id)
        #expect(store.workoutEntries[0].sets.count == 1)
        #expect(store.workoutEntries[0].sets[0].isEmpty)
    }

    @Test func updateSetMutatesInPlace() {
        let (store, entry) = makeStore()
        let setId = entry.sets[0].id
        store.updateSet(entryId: entry.id, setId: setId) { $0.weightKg = 110 }
        #expect(store.workoutEntries[0].sets[0].weightKg == 110)
        #expect(store.workoutEntries[0].sets[0].reps == 5)
    }

    @Test func removeSetAndEntry() {
        let (store, entry) = makeStore()
        store.removeSet(entryId: entry.id, setId: entry.sets[0].id)
        #expect(store.workoutEntries[0].sets.isEmpty)

        store.removeWorkoutEntry(id: entry.id)
        #expect(store.workoutEntries.isEmpty)
    }

    @Test func entryNoteTrimsAndNilsWhenBlank() {
        let (store, entry) = makeStore()
        store.setEntryNote(entryId: entry.id, note: "  felt strong  ")
        #expect(store.workoutEntries[0].note == "  felt strong  ", "Untouched while typing, or spaces can't be typed")
        #expect(store.makeNote(defaultDate: .now)?.workoutEntries[0].note == "felt strong")

        store.setEntryNote(entryId: entry.id, note: "   ")
        #expect(store.makeNote(defaultDate: .now)?.workoutEntries[0].note == nil)
    }

    @Test func clearWipesEntries() {
        let (store, _) = makeStore()
        store.clear()
        #expect(store.workoutEntries.isEmpty)
    }

    @Test func populateCarriesEntries() {
        let entry = WorkoutEntry(name: "Bench", sets: [WorkoutSet(reps: 8, weightKg: 80)])
        let note = MockNote(
            occurredAt: .now,
            type: .workout,
            content: .text(title: "Push day", message: nil),
            workoutEntries: [entry]
        )
        let store = NoteDraftStore()
        store.populate(from: note)
        #expect(store.workoutEntries == [entry])
        #expect(store.selectedType == .workout)
    }

    @Test func entriesCountTowardIsEmpty() {
        let (store, _) = makeStore()
        // Title is blank, body is blank — but the log has data, so the
        // draft is NOT empty (an accidental dismissal must preserve it,
        // and Cancel must confirm).
        #expect(!store.isEmpty)
    }

    @Test func mutationsOnUnknownIdsAreNoOps() {
        let (store, entry) = makeStore()
        store.addSet(entryId: UUID())
        store.removeSet(entryId: entry.id, setId: UUID())
        store.updateSet(entryId: UUID(), setId: UUID()) { $0.reps = 99 }
        store.setEntryNote(entryId: UUID(), note: "x")

        #expect(store.workoutEntries[0].sets.count == 1)
        #expect(store.workoutEntries[0].sets[0].reps == 5)
        #expect(store.workoutEntries[0].note == nil)
    }
}
