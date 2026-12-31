import Foundation
import Supabase
import SwiftUI
import Testing
@testable import DailyCadence

/// What actually reaches the server. These run the real `TimelineStore`,
/// `NotesRepository` and Supabase SDK, with only the network replaced, so an
/// encoding that silently leaves a field out shows up here.
@MainActor
struct NoteSyncTests {
    private let userId = UUID()

    private func makeStore(
        _ server: StubServer, outbox: NoteOutbox? = nil, storage: StubStorage = StubStorage(),
        library: LibraryStore? = nil
    ) -> TimelineStore {
        let repository = NotesRepository(
            client: server.client, mediaStorage: storage, backgroundStorage: storage
        )
        return TimelineStore(
            initialNotes: [], repository: repository, outbox: outbox ?? NoteOutbox(root: nil),
            library: library ?? LibraryStore(repository: repository)
        ) { [userId] in userId }
    }

    private func reminder(_ title: String = "Dentist") -> MockNote {
        MockNote(
            occurredAt: .now, type: .appointment, content: .text(title: title),
            titleStyle: TextStyle(fontId: "inter", colorId: nil),
            notificationOffsets: [60], repeatRule: RepeatRule(kind: .monthly), tags: ["dental"]
        )
    }

    // MARK: - Coming back online

    @Test func theWeekStripReachesDaysFromYearsAgo() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = Date(timeIntervalSince1970: 1_798_329_600) // Sunday, December 27, 2026
        func week(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset * 7, to: now)! }
        #expect(WeekStripView.base(for: week(-52), now: now, calendar: calendar) == now)
        #expect(WeekStripView.base(for: week(-53), now: now, calendar: calendar) == week(-53))
        #expect(WeekStripView.base(for: now, now: week(-125), calendar: calendar) == now, "And back to today")
    }

    @Test func theWeekStripRecoversAfterAFailedStart() async throws {
        let server = StubServer()
        let store = makeStore(server)
        store.add(reminder("On the server"))
        try await server.settle(store)

        server.isOffline = true
        let storage = StubStorage()
        let repository = NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
        let strip = WeekStripStore(repository: repository)
        let today = Calendar.current.startOfDay(for: .now)
        let nextMonth = Calendar.current.date(byAdding: .month, value: 1, to: today)!
        await strip.load(userId: userId, day: .now, unsentDays: [today, nextMonth])
        #expect(strip.daysWithNotes == [today], "A note written offline has its dot")

        let empty = WeekStripStore(repository: repository)
        await empty.load(userId: userId, day: .now, unsentDays: [])
        #expect(empty.daysWithNotes.isEmpty)

        let reopened = makeStore(server)
        await reopened.load(userId: userId)
        #expect(reopened.loadFailed && reopened.recoveries == 0)

        server.isOffline = false
        await reopened.load(userId: userId)
        #expect(!reopened.loadFailed && reopened.recoveries == 1, "Tells the rest of the app to load again")
        await empty.load(userId: userId, day: .now, unsentDays: [])
        #expect(empty.daysWithNotes == [today], "Same week as before, but it never loaded")
    }

    // MARK: - Library

    private func makeLibrary(_ server: StubServer) -> LibraryStore {
        let storage = StubStorage()
        return LibraryStore(
            repository: NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
        ) { [userId] in userId }
    }

    @Test func libraryFollowsEveryChangeWithoutFetchingAgain() async throws {
        let server = StubServer()
        let library = makeLibrary(server)
        let store = makeStore(server, library: library)
        let old = MockNote(occurredAt: .now - 90 * 86_400, type: .recipe, content: .text(title: "Kimchi jjigae"))
        store.add(old)
        try await server.settle(store)
        await library.load(userId: userId, timeline: store)
        #expect(library.entries.map(\.note.timelineTitle) == ["Kimchi jjigae"])

        let new = reminder()
        store.add(new)
        #expect(library.entries.map(\.note.timelineTitle) == ["Dentist", "Kimchi jjigae"], "Newest first")
        store.markCompleted(noteId: new.id)
        #expect(library.note(new.id)?.completedAt != nil)

        // Months back: only Library has it loaded.
        store.delete(noteId: old.id)
        #expect(library.note(old.id) == nil)
        try await server.settle(store)
        #expect(server.row(old.id)?["deleted_at"] is String)
        guard case .deleted(let deleted)? = store.notice else { Issue.record("No undo offered"); return }
        store.restore(deleted)
        #expect(library.note(old.id) != nil)
        try await server.settle(store)
        #expect(server.row(old.id)?["deleted_at"] is NSNull)
    }

    @Test func libraryShowsNotesThatAreNotSentYet() async throws {
        let server = StubServer()
        let library = makeLibrary(server)
        let store = makeStore(server, library: library)
        server.failWrites = true
        store.add(reminder("Offline"))
        try await waitUntil({ !store.unsavedNoteIds.isEmpty })
        await library.load(userId: userId, timeline: store)
        #expect(library.entries.map(\.note.timelineTitle) == ["Offline"])
    }

    @Test func recentlyDeletedListsOnlyDeletedNotes() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let kept = reminder("Kept"), gone = reminder("Gone")
        store.add(kept)
        store.add(gone)
        try await server.settle(store)
        store.delete(noteId: gone.id)
        try await server.settle(store)

        let storage = StubStorage()
        let repository = NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
        #expect(try await repository.fetchDeleted(userId: userId).map(\.id) == [gone.id])
        #expect(try await repository.fetchAll(userId: userId).map(\.id) == [kept.id])
    }

    // MARK: - Clearing fields

    @Test func turningThingsOffSendsExplicitNulls() async throws {
        let server = StubServer()
        let store = makeStore(server)
        var note = reminder()
        store.add(note)
        try await server.settle(store)

        note.notificationOffsets = []
        note.repeatRule = nil
        note.titleStyle = nil
        store.update(note)
        try await server.settle(store)

        let patch = try #require(server.requests.last { $0.method == "PATCH" }).json
        for column in ["notification_offsets", "repeat_rule", "title_style", "background_id", "structured_data"] {
            #expect(patch[column] is NSNull, "\(column) must be sent as null, or the server keeps the old value")
        }
        #expect(patch["title"] as? String == "Dentist")
        #expect(patch["tags"] as? [String] == ["dental"])
        #expect(patch["position"] == nil && patch["completed_at"] == nil, "Not this write's to touch")
    }

    @Test func undoingDoneClearsItOnTheServer() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let note = reminder()
        store.add(note)
        store.markCompleted(noteId: note.id)
        try await server.settle(store)
        #expect(server.row(note.id)?["completed_at"] is String)
        #expect(server.row(note.id)?["cancelled_at"] is NSNull)

        store.clearReminderResolution(noteId: note.id)
        try await server.settle(store)
        #expect(server.row(note.id)?["completed_at"] is NSNull)
    }

    @Test func columnsThisDeviceCouldNotReadAreLeftAlone() async throws {
        let server = StubServer()
        let store = makeStore(server)
        var note = reminder()
        store.add(note)
        try await server.settle(store)
        server.set(note.id, "background_id", UUID().uuidString)

        note.unreadColumns = [.background]
        store.update(note)
        try await server.settle(store)

        let patch = try #require(server.requests.last { $0.method == "PATCH" }).json
        #expect(patch["background_id"] == nil, "Saving must not remove a background that only failed to download")
        #expect(patch["repeat_rule"] != nil)
    }

    @Test func addingExercisesToAHealthImportKeepsItsSessionId() async throws {
        let server = StubServer()
        let store = makeStore(server)
        var note = MockNote(occurredAt: .now, type: .activity, content: .text(title: "Run"), healthImportUUID: "hk-1")
        store.add(note)
        note.workoutEntries = [WorkoutEntry(exerciseId: UUID(), name: "Plank", sets: [WorkoutSet(durationSeconds: 60)])]
        store.update(note)
        try await server.settle(store)

        let data = server.row(note.id)?["structured_data"] as? [String: Any]
        #expect(data?["kind"] as? String == "workout")
        #expect(data?["hk_uuid"] as? String == "hk-1", "Without it, the same session is imported again")
    }

    @Test func aClassIsSavedAndReadBack() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let note = MockNote(
            occurredAt: .now, type: .workout, content: .text(title: "Tuesday"),
            workoutDurationSeconds: 3600, workoutActivity: "Hot yoga", workoutEffort: .hard
        )
        store.add(note)
        try await server.settle(store)
        let data = server.row(note.id)?["structured_data"] as? [String: Any]
        #expect(data?["kind"] as? String == "workout")
        #expect(data?["activity"] as? String == "Hot yoga" && data?["effort"] as? String == "hard")

        let read = try #require(try await NotesRepository(client: server.client).fetchForDay(userId: userId, day: .now).first)
        #expect(read.workoutActivity == "Hot yoga" && read.workoutEffort == .hard && read.workoutDurationSeconds == 3600)
    }

    @Test(arguments: ["details", "workout", "health_import"])
    func noteDetailsRoundTripThroughTheRepository(kind: String) async throws {
        let server = StubServer()
        let store = makeStore(server)
        let repository = NotesRepository(client: server.client)
        let details = NoteDetails(
            mood: .good, feelings: ["Calm"], meal: .lunch, sleepMinutes: 420, sleepQuality: .good,
            author: "Ada", pagesRead: 14, bookStatus: .reading, checklist: [.init(text: "Pack", isDone: true)]
        )
        let note = MockNote(
            occurredAt: .now, type: kind == "workout" ? .workout : .mood,
            content: .text(title: "Details", message: "Body"),
            workoutActivity: kind == "workout" ? "Yoga" : nil,
            healthImportUUID: kind == "details" ? nil : "hk-1", details: details
        )
        store.add(note)
        try await server.settle(store)

        let structured = try #require(server.row(note.id)?["structured_data"] as? [String: Any])
        #expect(structured["kind"] as? String == kind)
        #expect(structured["details"] is [String: Any])
        #expect(structured["hk_uuid"] as? String == note.healthImportUUID)
        let fetched = try #require(try await repository.fetchForDay(userId: userId, day: .now).first)
        #expect(fetched.details == details && fetched.unreadColumns.isEmpty)
        #expect(fetched.healthImportUUID == note.healthImportUUID && fetched.workoutActivity == note.workoutActivity)
        #expect(fetched.timelineMessage == note.timelineMessage)

        var edited = fetched
        edited.details = nil
        store.update(edited)
        try await server.settle(store)
        let after = try #require(try await repository.fetchForDay(userId: userId, day: .now).first)
        #expect(after.details == nil && after.healthImportUUID == note.healthImportUUID)
        #expect(after.workoutActivity == note.workoutActivity)
    }

    @Test func detailsRoundTripAlongsideLegacyContent() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let repository = NotesRepository(client: server.client)
        let details = NoteDetails(checklist: [.init(text: "Check")])
        let variants: [MockNote.Content] = [
            .stat(title: "Distance", value: "4 km", sub: "Trail"), .list(title: "Gear", items: ["Hat", "Boots"]),
            .quote(text: "Keep walking"),
        ]
        let notes = variants.map {
            MockNote(occurredAt: .now, type: .general, content: $0, details: details)
        }
        for note in notes { store.add(note) }
        try await server.settle(store)

        let fetched = try await repository.fetchForDay(userId: userId, day: .now)
        for note in notes {
            let read = try #require(fetched.first { $0.id == note.id })
            #expect(read.content == note.content && read.details == details)
        }
    }

    @Test(arguments: ["future_kind", "details", "workout", "health_import"])
    func unreadDetailsSurviveALaterSave(kind: String) async throws {
        let server = StubServer()
        let store = makeStore(server)
        let repository = NotesRepository(client: server.client)
        let note = MockNote(occurredAt: .now, type: .general, content: .text(title: "Before"))
        store.add(note)
        try await server.settle(store)

        let unreadPayload: [String: Any] = [
            "kind": kind, "activity": "Yoga", "hk_uuid": "hk-future", "details": ["mood": 99],
        ]
        server.set(note.id, "structured_data", unreadPayload)
        let fetched = try #require(try await repository.fetchForDay(userId: userId, day: .now).first)
        #expect(fetched.timelineTitle == "Before" && fetched.details == nil)
        #expect(fetched.unreadColumns.contains(.structuredData))
        #expect(fetched.workoutActivity == (kind == "workout" ? "Yoga" : nil))
        let carriesHealthId = kind == "workout" || kind == "health_import"
        #expect(fetched.healthImportUUID == (carriesHealthId ? "hk-future" : nil))

        var edited = fetched
        edited.content = .text(title: "After")
        edited.details = NoteDetails(checklist: [.init(text: "Pack")])
        store.update(edited)
        try await server.settle(store)

        let patch = try #require(server.requests.last(where: { $0.method == "PATCH" })).json
        #expect(patch["structured_data"] == nil)
        #expect(server.row(note.id)?["title"] as? String == "After")
        let preserved = try #require(server.row(note.id)?["structured_data"] as? [String: Any])
        #expect(preserved["kind"] as? String == kind)
        #expect((preserved["details"] as? [String: Int])?["mood"] == 99)
    }

    @Test func twoQuickChecklistTapsBothReachTheSavedNote() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let first = NoteDetails.ChecklistItem(text: "Keys")
        let second = NoteDetails.ChecklistItem(text: "Wallet")
        let note = MockNote(
            occurredAt: .now, type: .general, content: .text(title: "Pack"),
            details: NoteDetails(checklist: [first, second])
        )
        store.add(note)
        try await server.settle(store)

        store.toggleChecklistItem(noteId: note.id, itemId: first.id)
        store.toggleChecklistItem(noteId: note.id, itemId: second.id)
        #expect(store.notes.first?.details?.checklist?.map(\.isDone) == [true, true])
        store.toggleChecklistItem(noteId: note.id, itemId: first.id)
        #expect(store.notes.first?.details?.checklist?.map(\.isDone) == [false, true])
        try await server.settle(store)
        let fetched = try #require(try await NotesRepository(client: server.client).fetchForDay(userId: userId, day: .now).first)
        #expect(fetched.details?.checklist?.map(\.isDone) == [false, true])
    }

    @Test func stylesPhotosAndUnknownBlocksComeBackFromTheServer() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let text = RichText(
            "Saturday\nthe ridge 🌄 at sunrise\nHeadlamp",
            lines: [.init(kind: .heading), .init(), .init(kind: .check, indent: 1, isChecked: true)],
            runs: [
                .init(start: 9, length: 12, look: .init(isBold: true, highlightId: NoteHighlight.butter.id)),
                .init(start: 24, length: 7, look: .init(fontId: "playfair", size: 20, colorId: "bold.teal", link: "https://a.example")),
            ]
        )
        let placement = MediaPlacement(group: UUID(), layout: .wrap, side: .left)
        let photo = MediaPayload(kind: .image, data: nil, aspectRatio: 1.5, ref: .init(provider: "supabase", path: "a/b.heic"))
        let note = MockNote(occurredAt: .now, type: .general, content: .text(title: "Cabin", body: [
            .paragraph(text), .media(photo, size: .small, placement: placement),
            TextBlock(kind: .unsupported(Data(#"{"kind":"map","lat":1.5}"#.utf8))),
        ]))
        store.add(note)
        try await server.settle(store)
        let body = try #require(server.row(note.id)?["body"] as? [[String: Any]])
        #expect(body[0]["text"] as? String == text.text, "Older versions of the app read the words")
        #expect(body[2]["kind"] as? String == "map" && body[2]["lat"] as? Double == 1.5)

        let fetched = try #require(try await NotesRepository(client: server.client).fetchForDay(userId: userId, day: .now).first)
        #expect(fetched.textBodyBlocks[0].text == text)
        #expect(fetched.textBodyBlocks[1].placement == placement && fetched.textBodyBlocks[1].isMedia)
        store.toggleCheck(noteId: note.id, block: store.notes[0].textBodyBlocks[0].id, line: 2)
        #expect(store.notes[0].textBodyBlocks[0].text?.lines[2].isChecked == false)
    }

    // MARK: - Failed and overlapping saves

    @Test func aNoteThatCannotBeSavedIsKeptAndSentLater() async throws {
        let server = StubServer()
        server.isOffline = true
        let store = makeStore(server)
        let note = reminder("Written on the subway")
        store.add(note)
        try await waitUntil { store.unsavedNoteIds == [note.id] }
        #expect(store.notes.map(\.timelineTitle) == ["Written on the subway"], "A failed save must not remove the note")

        server.isOffline = false
        store.retryUnsaved()
        try await server.settle(store)
        #expect(store.unsavedNoteIds.isEmpty)
        #expect(server.row(note.id)?["title"] as? String == "Written on the subway")
    }

    @Test func aFailedEditKeepsTheNewText() async throws {
        let server = StubServer()
        let store = makeStore(server)
        var note = reminder("First")
        store.add(note)
        try await server.settle(store)

        server.isOffline = true
        note.content = .text(title: "Second")
        store.update(note)
        try await waitUntil { !store.unsavedNoteIds.isEmpty }
        // A refresh while the edit is waiting must not bring the old text back.
        server.isOffline = false
        server.failWrites = true
        await store.load(userId: userId)
        #expect(store.notes.map(\.timelineTitle) == ["Second"])
    }

    @Test func anUnsentNoteSurvivesARelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = StubServer()
        server.isOffline = true
        let outbox = NoteOutbox(root: folder)
        let store = makeStore(server, outbox: outbox)
        let styled = RichText("Body with style", runs: [.init(start: 10, length: 5, look: .init(isBold: true))])
        let photo = MediaPayload(kind: .image, data: Data([1, 2, 3]), aspectRatio: 1.5, caption: "Snow")
        var note = reminder("Kept")
        note.content = .text(title: "Kept", body: [.paragraph(styled), .media(photo)])
        note.background = .image(.init(imageData: Data([9]), opacity: 0.5))
        store.add(note)
        try await waitUntil { !store.unsavedNoteIds.isEmpty }
        outbox.flush()

        // New process: same disk, nothing in memory, network back.
        server.isOffline = false
        let reopenedOutbox = NoteOutbox(root: folder)
        let reopened = makeStore(server, outbox: reopenedOutbox)
        await reopened.load(userId: userId)
        #expect(reopened.notes.map(\.timelineTitle) == ["Kept"], "Shown right away, before it's sent")
        #expect(reopened.notes.first?.textBodyBlocks.last?.mediaKind == .image)
        #expect(reopened.notes.first?.textBodyBlocks.first?.text == styled)
        try await server.settle(reopened)
        #expect(server.row(note.id)?["title"] as? String == "Kept")

        reopenedOutbox.flush()
        let another = NoteOutbox(root: folder)
        another.open(for: userId)
        #expect(another.changes.isEmpty, "Sent changes leave nothing behind on disk")
    }

    @Test func oneUsersUnsentNotesAreNotAnothers() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outbox = NoteOutbox(root: folder)
        outbox.open(for: userId)
        outbox.update(UUID()) { $0.note = reminder("Private") }
        outbox.close()
        outbox.open(for: UUID())
        #expect(outbox.changes.isEmpty)
        outbox.close()
        outbox.flush()
        outbox.open(for: userId)
        #expect(outbox.changes.count == 1)
    }

    @Test func anEditDuringTheFirstSaveIsNotLost() async throws {
        let server = StubServer()
        let storage = StubStorage(delay: .milliseconds(150))
        let store = makeStore(server, storage: storage)
        var note = MockNote(
            occurredAt: .now, type: .media,
            content: .media(MediaPayload(kind: .video, data: Data([1]), aspectRatio: 1, caption: "Before"))
        )
        store.add(note)
        try await Task.sleep(for: .milliseconds(30))  // upload under way
        note.content = .media(MediaPayload(kind: .video, data: Data([1]), aspectRatio: 1, caption: "After"))
        store.update(note)
        try await server.settle(store)

        #expect(server.requests.first { $0.isNoteWrite }?.method == "POST", "The insert has to come before the edit")
        let body = (server.row(note.id)?["body"] as? [[String: Any]])?.first
        #expect(body?["caption"] as? String == "After")
    }

    @Test func aRetryDoesNotUploadTheVideoAgain() async throws {
        let server = StubServer()
        server.failWrites = true
        let storage = StubStorage()
        let store = makeStore(server, storage: storage)
        let note = MockNote(
            occurredAt: .now, type: .media,
            content: .media(MediaPayload(kind: .video, data: Data([1]), posterData: Data([2]), aspectRatio: 1))
        )
        store.add(note)
        try await waitUntil { !store.unsavedNoteIds.isEmpty }
        #expect(storage.uploads == 2, "The video and its poster")

        server.failWrites = false
        store.retryUnsaved()
        try await server.settle(store)
        #expect(storage.uploads == 2, "Only the row write should be repeated")
    }

    @Test func aSaveWhoseReplyWasLostDoesNotFailAsADuplicate() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let note = reminder("Twice")
        server.dropRepliesToWrites = true
        store.add(note)
        try await waitUntil { !store.unsavedNoteIds.isEmpty }
        #expect(server.row(note.id) != nil, "The row landed; only the reply was lost")

        server.dropRepliesToWrites = false
        store.retryUnsaved()
        try await server.settle(store)
        #expect(store.unsavedNoteIds.isEmpty)
    }

    @Test func deletingAnUnsentNoteAsksNothingOfTheServer() async throws {
        let server = StubServer()
        server.isOffline = true
        let store = TimelineStore(
            initialNotes: [], repository: NotesRepository(client: server.client), outbox: NoteOutbox(root: nil),
            currentUserId: { nil }  // never gets as far as sending
        )
        let note = reminder()
        store.add(note)
        store.delete(noteId: note.id)
        #expect(store.unsavedNoteIds.isEmpty && store.notes.isEmpty)
        #expect(server.requests.isEmpty)
    }

    private func photoNote(caption: String? = nil) -> MockNote {
        MockNote(
            occurredAt: .now, type: .media,
            content: .media(MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1, caption: caption))
        )
    }

    @Test func deletingDuringTheFirstSaveDeletesTheRow() async throws {
        let server = StubServer()
        let storage = StubStorage(delay: .milliseconds(100))
        let store = makeStore(server, storage: storage)
        let note = photoNote()
        store.add(note)
        try await Task.sleep(for: .milliseconds(20))
        store.delete(noteId: note.id)
        // Past the upload: an insert that shouldn't happen comes after it.
        try await waitUntil({ storage.uploads == 1 && server.row(note.id) != nil })
        try await server.settle(store)
        #expect(server.row(note.id)?["deleted_at"] is String)
        await store.load(userId: userId)
        #expect(store.notes.isEmpty)
    }

    @Test func anEditSurvivesDeleteAndUndoDuringTheFirstSave() async throws {
        let server = StubServer()
        let store = makeStore(server, storage: StubStorage(delay: .milliseconds(100)))
        let note = photoNote(caption: "Before")
        store.add(note)
        try await Task.sleep(for: .milliseconds(20))
        store.updateMediaDetails(noteId: note.id, caption: "After", occurredAt: .now)
        store.delete(noteId: note.id)
        guard case .deleted(let deleted)? = store.notice else { Issue.record("No undo offered"); return }
        store.restore(deleted)
        try await waitUntil({ server.row(note.id) != nil })
        try await server.settle(store)
        let row = try #require(server.row(note.id))
        #expect(String(describing: row).contains("After"))
        #expect(row["deleted_at"] is NSNull)
    }

    @Test func editingTheNextOccurrenceAfterALostReplyIsSaved() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: store.selectedDate)!
        await store.prefetch(userId: userId, day: tomorrow)
        let note = MockNote(
            occurredAt: store.selectedDate, type: .appointment, content: .text(title: "Vitamins"),
            notificationOffsets: [0], repeatRule: RepeatRule(kind: .daily)
        )
        store.add(note)
        try await server.settle(store)
        let nextId = MockNote.nextOccurrenceId(for: note.id)
        server.dropRepliesToWrites = true
        store.markCompleted(noteId: note.id)
        try await waitUntil({ server.row(nextId) != nil && store.unsavedNoteIds.contains(nextId) })

        server.dropRepliesToWrites = false
        var next = try #require(store.findLoadedNote(by: nextId))
        next.content = .text(title: "Vitamins and iron")
        store.update(next)
        store.retryUnsaved()
        try await server.settle(store)
        #expect(server.row(nextId)?["title"] as? String == "Vitamins and iron")
    }

    @Test func anEditSavedDuringSignOutStaysWithItsOwner() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = NoteOutbox(root: root)
        let store = makeStore(StubServer(), outbox: outbox)
        let other = UUID()
        outbox.open(for: userId)
        store.resetForUserChange()
        let edited = reminder("Edited while signing out")
        store.update(edited)
        #expect(store.notes.isEmpty)

        outbox.open(for: other)
        #expect(outbox.changes.isEmpty, "Not the next person's note")
        outbox.open(for: userId)
        #expect(outbox.changes[edited.id]?.note == edited)

        outbox.erase(userId: userId)
        store.update(edited)
        outbox.open(for: userId)
        #expect(outbox.changes.isEmpty, "A deleted account keeps nothing")
    }

    @Test func aChangeThatCannotBeStoredIsReported() async throws {
        let blocked = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: blocked)  // a file where the folder should go
        defer { try? FileManager.default.removeItem(at: blocked) }
        let outbox = NoteOutbox(root: blocked)
        outbox.open(for: userId)
        let id = UUID()
        outbox.update(id) { $0.note = reminder() }
        try await waitUntil({ outbox.unstoredIds == [id] })
        outbox.remove(id)
        #expect(outbox.unstoredIds.isEmpty)
    }

    @Test func pinningKeepsAnEditThatALateFetchMissed() async throws {
        let server = StubServer()
        let store = makeStore(server)
        var note = reminder("Old")
        store.add(note)
        try await server.settle(store)
        let old = note, fetchStarted = Date.now
        note.content = .text(title: "New")
        store.update(note)
        try await server.settle(store)
        store.togglePin(note.id)
        defer { PinStore.shared.forget(note.id) }
        #expect(store.withLocalChanges([old], fetchedAt: fetchStarted).map(\.timelineTitle) == ["New"])
        try await server.settle(store)
        let shown = store.withLocalChanges([old], fetchedAt: fetchStarted)
        #expect(shown.map(\.timelineTitle) == ["New"] && shown.first?.pinnedAt != nil)
    }

    @Test func aDeletedNextOccurrenceComesBackWhenDoneAgain() async throws {
        let server = StubServer()
        let store = makeStore(server)
        let day = store.selectedDate
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        await store.prefetch(userId: userId, day: tomorrow)
        let note = MockNote(
            occurredAt: day, type: .appointment, content: .text(title: "Vitamins"),
            notificationOffsets: [0], repeatRule: RepeatRule(kind: .daily)
        )
        let nextId = MockNote.nextOccurrenceId(for: note.id)
        store.add(note)
        store.markCompleted(noteId: note.id)
        try await server.settle(store)
        store.clearReminderResolution(noteId: note.id)
        store.delete(noteId: nextId)
        try await server.settle(store)
        #expect(server.row(nextId)?["deleted_at"] is String)

        store.markCompleted(noteId: note.id)
        try await server.settle(store)
        #expect(server.row(nextId)?["deleted_at"] is NSNull, "Otherwise the series ends here")
    }

    // MARK: - Reading

    @Test func pinsAndResolutionComeBackAfterARelaunch() async throws {
        let server = StubServer()
        let first = makeStore(server)
        let note = reminder()
        first.add(note)
        first.togglePin(note.id)
        first.markCancelled(noteId: note.id)
        try await server.settle(first)

        PinStore.shared.unpin(note.id)
        let second = makeStore(server)
        await second.load(userId: userId)
        #expect(PinStore.shared.isPinned(note.id))
        #expect(second.notes.first?.cancelledAt != nil)
        PinStore.shared.unpin(note.id)
    }

    @Test func aFailedLoadIsNotAnEmptyDay() async {
        let server = StubServer()
        server.isOffline = true
        let store = makeStore(server)
        await store.load(userId: userId)
        #expect(store.loadFailed && !store.hasLoaded)

        server.isOffline = false
        await store.load(userId: userId)
        #expect(!store.loadFailed && store.hasLoaded)
    }

    @Test func fetchingTheSameNoteTwiceGivesEqualNotes() async throws {
        let server = StubServer()
        let store = makeStore(server)
        store.add(MockNote(occurredAt: .now, type: .mood, content: .text(title: "A", message: "b")))
        try await server.settle(store)
        let repository = NotesRepository(client: server.client)
        let once = try await repository.fetchForDay(userId: userId, day: .now)
        let again = try await repository.fetchForDay(userId: userId, day: .now)
        #expect(once == again && once.count == 1, "Unequal notes redraw every card on each refresh")
    }
}

// MARK: - Stand-ins

@MainActor
func waitUntil(
    _ condition: () -> Bool, _ detail: @autoclosure () -> String = "",
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition(), "Timed out. \(detail())", sourceLocation: sourceLocation)
}

/// A few rows of `notes` behind real HTTP requests.
final class StubServer: @unchecked Sendable {
    struct Request {
        let method: String
        let path: String
        let json: [String: Any]
        var isNoteWrite: Bool { path.hasSuffix("/notes") && method != "GET" }
    }

    private let lock = NSLock()
    private let host = "\(UUID().uuidString.lowercased()).test"
    private var rows: [String: [String: Any]] = [:]
    private var log: [Request] = []
    var isOffline = false
    var failWrites = false
    var dropRepliesToWrites = false
    /// How many more requests to delete rows succeed.
    var deletesAllowed = Int.max
    /// What the `Date` header says.
    var date = Date.now
    private static let typeIds = Dictionary(uniqueKeysWithValues: NoteType.builtIn.map { ($0.rawValue, UUID().uuidString) })

    let client: SupabaseClient

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        client = SupabaseClient(
            supabaseURL: URL(string: "http://\(host)")!,
            supabaseKey: "test",
            options: .init(
                auth: .init(storage: NoSessionStorage(), emitLocalSessionAsInitialSession: true),
                global: .init(session: URLSession(configuration: config))
            )
        )
        StubProtocol.register(self, host: host)
    }

    var requests: [Request] { lock.withLock { log } }
    func row(_ id: UUID) -> [String: Any]? { lock.withLock { rows[id.uuidString.lowercased()] } }
    func set(_ id: UUID, _ column: String, _ value: Any) {
        lock.withLock { rows[id.uuidString.lowercased()]?[column] = value }
    }

    /// Waits until the store has nothing left to send.
    @MainActor func settle(
        _ store: TimelineStore, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        try await waitUntil(
            { store.unsentNoteIds.isEmpty }, "Last error: \(store.lastError ?? "none")",
            sourceLocation: sourceLocation
        )
    }

    /// The `exercises` table, with its rule that a name is used once.
    private var exerciseRows: [[String: Any]] = []
    var exercises: [[String: Any]] { lock.withLock { exerciseRows } }
    func addExercise(_ id: UUID, _ name: String) {
        lock.withLock { exerciseRows.append(Self.exercise(["id": id.uuidString, "name": name, "user_id": UUID().uuidString])) }
    }
    private static func exercise(_ json: [String: Any]) -> [String: Any] {
        ["muscle_groups": [String](), "created_at": "2026-01-01T00:00:00Z", "deleted_at": NSNull()].merging(json) { $1 }
    }

    /// The user's own rows in `note_types`.
    private var ownTypes: [String: [String: Any]] = [:]
    var noteTypes: [[String: Any]] { lock.withLock { Array(ownTypes.values) } }
    /// Removes a type as another device would, with its notes moved.
    func removeType(_ id: UUID) {
        lock.withLock {
            ownTypes[id.uuidString.lowercased()] = nil
            for (key, row) in rows where Self.isSame(row["type_id"], id.uuidString) { rows[key]!["type_id"] = Self.typeIds["general"]! }
        }
    }
    func typeName(ofNote id: UUID) -> String? {
        lock.withLock {
            let type = rows[id.uuidString.lowercased()]?["type_id"]
            return Self.typeIds.first { Self.isSame($0.value, type) }?.key
                ?? (type as? String).flatMap { ownTypes[$0.lowercased()]?["display_name"] as? String }
        }
    }
    private static func isSame(_ a: Any?, _ b: Any?) -> Bool { (a as? String)?.lowercased() == (b as? String)?.lowercased() }
    private static let foreignKeyError = ["code": "23503", "message": "violates foreign key constraint"]

    private func respondToTypes(_ method: String, _ query: [URLQueryItem], _ json: [String: Any]) -> (Int, Any?) {
        func filter(_ name: String) -> String? { query.first { $0.name == name }?.value?.replacing("eq.", with: "") }
        if method == "GET" {
            if let slug = filter("slug") { return (200, ["id": Self.typeIds[slug]!]) }
            let isOwn = query.contains { $0.name == "created_by_user_id" && $0.value?.hasPrefix("eq.") == true }
            if isOwn { return (200, Array(ownTypes.values)) }
            return (200, Self.typeIds.map { ["id": $0.value, "slug": $0.key] })
        }
        if failWrites { return (503, ["message": "unavailable"]) }
        let id = (filter("id") ?? json["id"] as! String).lowercased()
        switch method {
        case "POST" where ownTypes[id] != nil: return (409, ["code": "23505", "message": "duplicate key"])
        case "POST": ownTypes[id] = json
        case "PATCH": ownTypes[id]?.merge(json) { $1 }
        default:
            if rows.values.contains(where: { Self.isSame($0["type_id"], id) }) { return (409, Self.foreignKeyError) }
            ownTypes[id] = nil
        }
        return (200, nil)
    }

    /// The `workout_sets` view, newest first.
    private var sets: [[String: Any]] = []
    func addSets(_ count: Int, of exercise: UUID, kg: Double, at date: String) {
        lock.withLock {
            for index in 0..<count {
                sets.append([
                    "note_id": UUID().uuidString, "user_id": UUID().uuidString, "occurred_at": date, "exercise_id": exercise.uuidString,
                    "exercise_name": "Lift", "entry_index": 0, "set_index": index, "weight_kg": kg, "reps": 5,
                ])
            }
        }
    }

    private(set) var backgrounds: [String: [String: Any]] = [:]
    func addBackgroundPhoto(_ id: UUID, path: String) {
        lock.withLock {
            backgrounds[id.uuidString.lowercased()] = [
                "id": id.uuidString, "kind": "image", "image_url": path, "opacity": 0.5,
            ]
        }
    }

    /// The filters these tests depend on. Others are ignored.
    private static func matches(_ row: [String: Any], _ filters: [URLQueryItem]) -> Bool {
        filters.allSatisfy { filter in
            let value = filter.value ?? ""
            switch filter.name {
            case "deleted_at":
                let deleted = row["deleted_at"] as? String
                if value.hasPrefix("lt.") { return deleted.map { $0 < value.dropFirst(3) } ?? false }
                return (deleted != nil) == value.hasPrefix("not.")
            case "structured_data->>hk_uuid":
                return (row["structured_data"] as? [String: Any])?["hk_uuid"] is String
            case "id" where value.hasPrefix("in."):
                return value.lowercased().contains((row["id"] as! String).lowercased())
            default:
                return true
            }
        }
    }

    func respond(to request: URLRequest, body: Data) throws -> (Int, Any?) {
        try lock.withLock {
            let method = request.httpMethod ?? "GET"
            let url = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            if isOffline { throw URLError(.notConnectedToInternet) }
            log.append(Request(method: method, path: url.path, json: json))
            if url.path.hasSuffix("/note_types") {
                return respondToTypes(method, url.queryItems ?? [], json)
            }
            if url.path.hasSuffix("/backgrounds"), method == "GET" || method == "DELETE" {
                let id = url.queryItems?.first { $0.name == "id" }?.value.map { String($0.dropFirst(3)).lowercased() }
                let kind = url.queryItems?.first { $0.name == "kind" }?.value.map { String($0.dropFirst(3)) }
                let found = backgrounds.values.filter { row in
                    (id == nil || (row["id"] as! String).lowercased() == id) && (kind == nil || row["kind"] as? String == kind)
                }
                if method == "DELETE", let id { backgrounds[id] = nil }
                let wantsOne = request.value(forHTTPHeaderField: "Accept")?.contains("pgrst.object") == true
                return (200, wantsOne ? found.first ?? [:] : found)
            }
            if url.path.hasSuffix("/backgrounds"), method == "POST" {
                return (201, json.merging(["id": UUID().uuidString]) { old, _ in old })
            }
            if url.path.hasSuffix("/workout_sets") {
                let items = url.queryItems ?? []
                let skipped = items.filter { $0.name == "exercise_id" }.compactMap(\.value).joined().lowercased()
                let limit = items.first { $0.name == "limit" }?.value.flatMap(Int.init) ?? 1000
                return (200, Array(sets.filter { !skipped.contains(($0["exercise_id"] as! String).lowercased()) }.prefix(limit)))
            }
            if url.path.hasSuffix("/exercises") {
                func name(_ row: [String: Any]) -> String { (row["name"] as! String).lowercased() }
                if method == "GET" {
                    let wanted = url.queryItems?.first { $0.name == "name" }?.value.map { String($0.dropFirst("ilike.".count)) }
                    return (200, exerciseRows.filter { wanted == nil || name($0) == wanted })
                }
                if failWrites { return (503, ["message": "unavailable"]) }
                let isTaken = exerciseRows.contains { name($0) == name(json) || $0["id"] as? String == json["id"] as? String }
                if isTaken { return (409, ["code": "23505", "message": "duplicate key"]) }
                exerciseRows.append(Self.exercise(json))
                if dropRepliesToWrites { throw URLError(.networkConnectionLost) }
                return (201, exerciseRows.last)
            }
            guard url.path.hasSuffix("/notes") else { return (404, ["message": url.path]) }

            if method == "GET" {
                return (200, rows.values.filter { Self.matches($0, url.queryItems ?? []) }.map { row in
                    let data = row["structured_data"] as? [String: Any]
                    return row.merging(["hk_uuid": data?["hk_uuid"] ?? NSNull()]) { $1 }
                })
            }
            if failWrites { return (503, ["message": "unavailable"]) }
            if let type = json["type_id"] as? String, ownTypes[type.lowercased()] == nil,
               !Self.typeIds.values.contains(where: { Self.isSame($0, type) }) {
                return (409, Self.foreignKeyError)
            }
            if method == "PATCH", let old = url.queryItems?.first(where: { $0.name == "type_id" })?.value?.dropFirst(3) {
                for (key, row) in rows where Self.isSame(row["type_id"], String(old)) { rows[key]!.merge(json) { $1 } }
                return (204, nil)
            }
            let wantsRows = request.value(forHTTPHeaderField: "Prefer")?.contains("representation") == true
            var touched: [[String: Any]] = []
            if method == "DELETE" {
                guard deletesAllowed > 0 else { return (503, ["message": "unavailable"]) }
                deletesAllowed -= 1
                touched = rows.values.filter { Self.matches($0, url.queryItems ?? []) }
                for row in touched { rows[(row["id"] as! String).lowercased()] = nil }
            } else if method == "POST" {
                let id = (json["id"] as! String).lowercased()
                guard rows[id] == nil else { return (409, ["code": "23505", "message": "duplicate key"]) }
                var row: [String: Any] = [
                    "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
                ]
                for column in ["completed_at", "cancelled_at", "pinned_at", "deleted_at"] { row[column] = NSNull() }
                rows[id] = row.merging(json) { $1 }
                touched = [rows[id]!]
            } else if let filter = url.queryItems?.first(where: { $0.name == "id" })?.value {
                let id = String(filter.dropFirst(3)).lowercased()
                if rows[id] != nil {
                    rows[id]!.merge(json) { $1 }
                    touched = [rows[id]!]
                }
            }
            if dropRepliesToWrites { throw URLError(.networkConnectionLost) }
            return (method == "POST" ? 201 : 200, wantsRows ? touched : nil)
        }
    }
}

private struct NoSessionStorage: AuthLocalStorage {
    func store(key: String, value: Data) {}
    func retrieve(key: String) -> Data? { nil }
    func remove(key: String) {}
}

/// Counts uploads and hands back a made-up path.
final class StubStorage: MediaStorage, @unchecked Sendable {
    let providerId = "stub"
    private let lock = NSLock()
    private var count = 0
    private let delay: Duration
    var uploads: Int { lock.withLock { count } }
    private var removed: [String] = []
    var deletedPaths: Set<String> { lock.withLock { Set(removed) } }

    init(delay: Duration = .zero) { self.delay = delay }

    func upload(_ data: Data, contentType: String, userId: UUID, filename: String) async throws -> MediaRef {
        try await Task.sleep(for: delay)
        lock.withLock { count += 1 }
        return MediaRef(provider: providerId, path: filename)
    }
    func signedURL(for ref: MediaRef, ttlSeconds: Int) async throws -> URL { URL(string: "data:;base64,AQID")! }
    func delete(_ ref: MediaRef) async throws { lock.withLock { removed.append(ref.path) } }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var servers: [String: StubServer] = [:]
    private static let lock = NSLock()

    static func register(_ server: StubServer, host: String) { lock.withLock { servers[host] = server } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let host = request.url?.host,
              let server = Self.lock.withLock({ Self.servers[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)); return
        }
        do {
            let (status, reply) = try server.respond(to: request, body: Self.body(of: request))
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json", "Date": Self.httpDate(server.date)]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let reply { client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: reply)) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    private static func httpDate(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return format.string(from: date)
    }

    /// URLSession moves a request's body into a stream before we see it.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while case let read = stream.read(&buffer, maxLength: buffer.count), read > 0 { data.append(contentsOf: buffer[..<read]) }
        return data
    }
}
