import Foundation
import Testing
@testable import DailyCadence

/// Reading without a connection, and deleting for good. Real stores and
/// requests, with the network replaced: see `NoteSyncTests`.
@MainActor
struct OfflineAndDeletionTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let userId = UUID()
    private let server = StubServer()
    private let storage = StubStorage()
    private var repository: NotesRepository {
        NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
    }

    private func makeStores() -> (timeline: TimelineStore, library: LibraryStore) {
        let library = LibraryStore(repository: repository, root: root) { [userId] in userId }
        let timeline = TimelineStore(
            initialNotes: [], repository: repository, outbox: NoteOutbox(root: nil), library: library
        ) { [userId] in userId }
        return (timeline, library)
    }

    private func photo(_ path: String) -> MediaPayload {
        MediaPayload(kind: .image, aspectRatio: 1, ref: MediaRef(provider: "stub", path: path),
                     thumbnailRef: MediaRef(provider: "stub", path: "\(path)-thumb"))
    }

    // MARK: - Offline

    @Test func anOldDayCanBeReadOfflineAfterARelaunch() async throws {
        let day = Calendar.current.startOfDay(for: .now - 90 * 86_400)
        let old = MockNote(occurredAt: day + 3600, type: .mood, content: .text(title: "In the autumn"))
        let other = MockNote(occurredAt: day - 3600, type: .mood, content: .text(title: "The day before"))
        let (first, firstLibrary) = makeStores()
        first.add(old)
        first.add(other)
        try await server.settle(first)
        await firstLibrary.load(userId: userId, timeline: first)
        firstLibrary.saveOfflineCopy(userId: userId)

        server.isOffline = true
        let (timeline, library) = makeStores()
        timeline.selectDate(day)
        await timeline.load(userId: userId)
        #expect(timeline.notes.map(\.id) == [old.id])
        #expect(timeline.loadFailed, "It still says so, and tries again later")
        #expect(library.entries.count == 2)

        // An offline edit shows, and a deleted note stays gone.
        timeline.delete(noteId: old.id)
        timeline.selectDate(day - 86_400)
        timeline.selectDate(day)
        await timeline.load(userId: userId)
        #expect(timeline.notes.isEmpty)
    }

    @Test func theCopyLeavesOutPhotosAndLosesNothingWhenSaved() async throws {
        let background = MockNote.ImageBackground(imageData: Data(repeating: 7, count: 50_000), cacheKey: UUID().uuidString)
        let (timeline, library) = makeStores()
        // Loaded first, so the new note arrives with its bytes and not from the server.
        await library.load(userId: userId, timeline: timeline)
        timeline.add(MockNote(occurredAt: .now, type: .media, content: .media(
            MediaPayload(kind: .image, data: Data(repeating: 9, count: 50_000), aspectRatio: 1)
        ), background: .image(background)))
        try await server.settle(timeline)
        library.saveOfflineCopy(userId: userId)
        let file = root.appending(path: "\(userId.uuidString.lowercased()).plist")
        #expect(try Data(contentsOf: file).count < 5_000)

        server.isOffline = true
        let (_, reopened) = makeStores()
        reopened.openOfflineCopy(userId: userId)
        let note = try #require(reopened.entries.first?.note)
        #expect(note.mediaPayload?.ref != nil)
        #expect(note.unreadColumns.contains(.background), "Saving it mustn't clear the background")

        reopened.eraseOfflineCopy(userId: userId)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aPhotoStillUploadingIsLeftOutOfTheCopy() async throws {
        let (timeline, library) = makeStores()
        await library.load(userId: userId, timeline: timeline)
        server.isOffline = true
        let content = MockNote.Content.media(MediaPayload(kind: .image, aspectRatio: 1))
        timeline.add(MockNote(occurredAt: .now, type: .media, content: content))
        timeline.add(MockNote(occurredAt: .now, type: .mood, content: .text(title: "Words")))
        #expect(library.entries.count == 2)
        library.saveOfflineCopy(userId: userId)
        let (_, reopened) = makeStores()
        reopened.openOfflineCopy(userId: userId)
        #expect(reopened.entries.map(\.note.timelineTitle) == ["Words"], "It could never be saved from there")
    }

    @Test func aNoteAddedBeforeTheFirstFailedLoadDoesNotHideTheRest() async throws {
        let (first, firstLibrary) = makeStores()
        first.add(MockNote(occurredAt: .now, type: .mood, content: .text(title: "Earlier")))
        try await server.settle(first)
        await firstLibrary.load(userId: userId, timeline: first)
        firstLibrary.saveOfflineCopy(userId: userId)

        server.isOffline = true
        let (timeline, _) = makeStores()
        timeline.add(MockNote(occurredAt: .now, type: .mood, content: .text(title: "Now")))
        await timeline.load(userId: userId)
        #expect(Set(timeline.notes.map(\.timelineTitle)) == ["Earlier", "Now"])
    }

    // MARK: - The next occurrence made from Library

    @Test func theNextOccurrenceKeepsABackgroundPhotoLibraryDidNotLoad() async throws {
        let backgroundId = UUID()
        server.addBackgroundPhoto(backgroundId, path: "wall.jpg")
        let (first, _) = makeStores()
        let reminder = MockNote(
            occurredAt: .now - 3600, type: .appointment, content: .text(title: "Water the plants"),
            repeatRule: RepeatRule(kind: .monthly)
        )
        first.add(reminder)
        try await server.settle(first)
        server.set(reminder.id, "background_id", backgroundId.uuidString)

        let (timeline, library) = makeStores()
        await library.load(userId: userId, timeline: timeline)
        #expect(library.note(reminder.id)?.unreadColumns.contains(.background) == true)
        timeline.markCompleted(noteId: reminder.id)
        try await server.settle(timeline)
        let next = try #require(server.row(MockNote.nextOccurrenceId(for: reminder.id)))
        #expect((next["background_id"] as? String)?.lowercased() == backgroundId.uuidString.lowercased())
        #expect(storage.uploads == 0, "It points to the same photo")
    }

    // MARK: - Deleting for good

    private func deleted(_ notes: [MockNote], at date: Date = .now, in timeline: TimelineStore) async throws {
        for note in notes { timeline.add(note) }
        try await server.settle(timeline)
        for note in notes { server.set(note.id, "deleted_at", date.ISO8601Format()) }
    }

    @Test func aPhotoAnotherNoteUsesIsKept() async throws {
        let (timeline, _) = makeStores()
        let shared = photo("shared"), own = photo("own")
        let gone = MockNote(occurredAt: .now, type: .general, content: .text(title: "Gone", body: [.media(shared), .media(own)]))
        let stays = MockNote(occurredAt: .now, type: .general, content: .text(title: "Stays", body: [.media(shared)]))
        try await deleted([gone], in: timeline)
        timeline.add(stays)
        try await server.settle(timeline)

        try await timeline.deleteForever([gone.id, stays.id], userId: userId)
        #expect(server.row(gone.id) == nil)
        #expect(server.row(stays.id) != nil, "Never deletes a note that isn't in Recently Deleted")
        #expect(storage.deletedPaths == ["own", "own-thumb"])
    }

    @Test func aPhotoInAnUnsentNoteIsKept() async throws {
        let (timeline, _) = makeStores()
        let gone = MockNote(occurredAt: .now, type: .media, content: .media(photo("a")))
        try await deleted([gone], in: timeline)
        server.failWrites = true
        timeline.add(MockNote(occurredAt: .now, type: .media, content: .media(photo("a"))))
        try await waitUntil { timeline.unsavedNoteIds.count == 1 }
        server.failWrites = false
        try await timeline.deleteForever([gone.id], userId: userId)
        #expect(storage.deletedPaths.isEmpty)
    }

    @Test func aBackgroundPhotoGoesWithItsLastNote() async throws {
        let id = UUID()
        server.addBackgroundPhoto(id, path: "wall.jpg")
        let (timeline, _) = makeStores()
        let a = MockNote(occurredAt: .now, type: .general, content: .text(title: "A"))
        let b = MockNote(occurredAt: .now, type: .general, content: .text(title: "B"))
        try await deleted([a, b], in: timeline)
        for note in [a, b] { server.set(note.id, "background_id", id.uuidString) }
        try await timeline.deleteForever([a.id], userId: userId)
        #expect(storage.deletedPaths.isEmpty && server.backgrounds.count == 1)
        try await timeline.deleteForever([b.id], userId: userId)
        #expect(storage.deletedPaths == ["wall.jpg"] && server.backgrounds.isEmpty)
    }

    @Test func aFailureHalfwayStillRemovesThePhotosOfWhatWent() async throws {
        let (timeline, _) = makeStores()
        let notes = (0..<51).map { MockNote(occurredAt: .now, type: .media, content: .media(photo("p\($0)"))) }
        try await deleted(notes, in: timeline)
        server.deletesAllowed = 1
        await #expect(throws: (any Error).self) {
            try await timeline.deleteForever(notes.map(\.id), userId: userId)
        }
        #expect(notes.count { server.row($0.id) != nil } == 1)
        #expect(storage.deletedPaths.count == 100, "50 photos and their thumbnails")
    }

    @Test func aRestoreThatHasNotSyncedIsNotDeleted() async throws {
        let (timeline, _) = makeStores()
        let note = MockNote(occurredAt: .now, type: .media, content: .media(photo("a")))
        try await deleted([note], in: timeline)
        server.failWrites = true
        timeline.restore(note)
        try await waitUntil { timeline.unsavedNoteIds.contains(note.id) }
        server.failWrites = false
        try await timeline.deleteForever([note.id], userId: userId)
        #expect(server.row(note.id) != nil && storage.deletedPaths.isEmpty)
    }

    @Test func offlineNothingIsDeleted() async throws {
        let (timeline, _) = makeStores()
        let gone = MockNote(occurredAt: .now, type: .media, content: .media(photo("a")))
        try await deleted([gone], in: timeline)
        server.isOffline = true
        await #expect(throws: (any Error).self) { try await timeline.deleteForever([gone.id], userId: userId) }
        #expect(server.row(gone.id) != nil && storage.deletedPaths.isEmpty)
    }

    @Test func aRecentHealthImportLeavesOnlyItsSessionId() async throws {
        let (timeline, _) = makeStores()
        let run = MockNote(occurredAt: .now, type: .activity, content: .text(title: "Run"), healthImportUUID: "abc")
        try await deleted([run], in: timeline)
        try await timeline.deleteForever([run.id], userId: userId)
        let row = try #require(server.row(run.id))
        #expect(row["title"] is NSNull && (row["body"] as? [Any])?.isEmpty == true)
        #expect(try await repository.fetchImportedHealthUUIDs(userId: userId) == ["abc"], "Or it'd be imported again")
        #expect(try await repository.fetchDeleted(userId: userId).isEmpty)
    }

    @Test func oldDeletedNotesGoAfterThirtyDaysButNeverWithoutNotice() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let (timeline, _) = makeStores()
        let old = MockNote(occurredAt: .now, type: .general, content: .text(title: "Old"))
        let recent = MockNote(occurredAt: .now, type: .general, content: .text(title: "Recent"))
        let day: TimeInterval = 86_400
        try await deleted([old], at: .now - 200 * day, in: timeline)
        try await deleted([recent], at: .now + 20 * day, in: timeline)

        await timeline.emptyOldDeletedNotes(userId: userId, defaults: defaults)
        await timeline.emptyOldDeletedNotes(userId: userId, defaults: defaults, now: .now + 29 * day)
        #expect(server.row(old.id) != nil, "Deleted long ago, but the 30 days start with this version")

        // A wrong date on the iPhone, which makes everything look old.
        await timeline.emptyOldDeletedNotes(userId: userId, defaults: defaults, now: .now + 900 * day)
        #expect(server.row(recent.id) != nil)

        defaults.removeObject(forKey: "deletedNotes.lastEmptied.\(userId.uuidString)")
        server.date = .now + 31 * day
        await timeline.emptyOldDeletedNotes(userId: userId, defaults: defaults, now: .now + 31 * day)
        #expect(server.row(old.id) == nil)
        #expect(server.row(recent.id) != nil)
    }
}
