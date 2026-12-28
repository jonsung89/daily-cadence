import Foundation
import Testing
@testable import DailyCadence

/// What happens to the note editor when iOS closes the app behind it.
/// Every test makes new stores, as a relaunch does.
@MainActor
struct DraftStorageTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let userId = UUID()
    private let yesterday = Date.now - 86_400

    private func timeline(_ notes: [MockNote] = []) -> TimelineStore {
        TimelineStore(initialNotes: notes, outbox: NoteOutbox(root: nil), library: LibraryStore(root: nil)) { nil }
    }

    private func relaunch(_ draft: NoteDraftStore, _ timeline: TimelineStore? = nil, as user: UUID? = nil) -> DraftStorage {
        let storage = DraftStorage(root: root)
        storage.open(for: user ?? userId, draft: draft, timeline: timeline ?? self.timeline())
        return storage
    }

    @Test func aPlainNoteComesBackWithEverythingInIt() {
        let draft = NoteDraftStore()
        draft.title = "Half a thou"
        draft.message = AttributedString("Trailing space ")
        draft.tags = ["family"]
        draft.background = .color(swatchId: "sage")
        draft.insertMedia(MediaPayload(kind: .image, data: Data([1, 2, 3]), aspectRatio: 1))
        let storage = DraftStorage(root: root)
        storage.save(SavedDraft(id: DraftStorage.sharedDraftId, contents: draft.contents, defaultDate: .now), userId: userId)
        storage.flush()

        let restored = NoteDraftStore()
        let reopened = relaunch(restored)
        #expect(restored.contents == draft.contents)
        #expect(reopened.unfinished.map(\.id) == [DraftStorage.sharedDraftId])
        #expect(restored.occurredAt == nil, "Same day, so it still follows the clock")
    }

    @Test func aWorkoutKeepsItsEmptySetsAndItsDay() throws {
        let workout = NoteDraftStore()
        workout.applyPreset(.workout())
        workout.addWorkoutEntry(exercise: Exercise(id: UUID(), name: "Squat", muscleGroups: [], createdAt: .now))
        let id = UUID()
        let storage = DraftStorage(root: root)
        storage.save(
            SavedDraft(id: id, contents: workout.contents, navTitle: "New workout", defaultDate: yesterday), userId: userId
        )
        storage.flush()

        let plain = NoteDraftStore()
        let reopened = relaunch(plain)
        let saved = try #require(reopened.unfinished.first)
        #expect(plain.isEmpty, "It isn't mixed into the plain new note")
        #expect(saved.id == id && saved.navTitle == "New workout")

        let resumed = NoteDraftStore()
        resumed.restore(saved)
        #expect(resumed.workoutEntries.first?.sets.count == 1)
        #expect(resumed.occurredAt == yesterday, "Finished today, but it was last night's workout")
    }

    @Test func anEditLeftOpenIsSaved() throws {
        let note = MockNote(occurredAt: .now, type: .general, content: .text(title: "Before"), tags: ["keep"])
        let editor = NoteDraftStore()
        editor.populate(from: note)
        editor.title = "After"
        let storage = DraftStorage(root: root)
        storage.save(SavedDraft(id: UUID(), contents: editor.contents, original: note, defaultDate: .now), userId: userId)
        storage.flush()

        let store = timeline([note])
        let reopened = relaunch(NoteDraftStore(), store)
        #expect(store.notes.map(\.timelineTitle) == ["After"])
        #expect(store.notes.first?.tags == ["keep"])
        #expect(reopened.unfinished.isEmpty)

        reopened.flush()
        let again = timeline([note])
        _ = relaunch(NoteDraftStore(), again)
        #expect(again.notes.map(\.timelineTitle) == ["Before"], "Saved once, not at every launch")
    }

    @Test func savedOrDiscardedDraftsDoNotComeBack() {
        let draft = NoteDraftStore()
        draft.title = "Done"
        let storage = DraftStorage(root: root)
        storage.save(SavedDraft(id: DraftStorage.sharedDraftId, contents: draft.contents, defaultDate: .now), userId: userId)
        storage.remove(DraftStorage.sharedDraftId, userId: userId)
        storage.flush()
        let restored = NoteDraftStore()
        #expect(relaunch(restored).unfinished.isEmpty)
        #expect(restored.isEmpty)
    }

    @Test func signingOutKeepsTheDraftForItsOwnerOnly() {
        let draft = NoteDraftStore()
        let storage = relaunch(draft)
        draft.title = "Private"
        storage.close(storing: draft)
        storage.flush()

        let someoneElse = NoteDraftStore()
        #expect(relaunch(someoneElse, as: UUID()).unfinished.isEmpty)
        #expect(someoneElse.isEmpty)
        let owner = NoteDraftStore()
        _ = relaunch(owner)
        #expect(owner.title == "Private")
    }
}
