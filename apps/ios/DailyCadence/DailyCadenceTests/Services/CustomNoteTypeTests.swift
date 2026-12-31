import Foundation
import SwiftUI
import Testing
@testable import DailyCadence

/// The user's own note types, through the real stores and requests.
@MainActor
struct CustomNoteTypeTests {
    private let userId = UUID()
    private let server = StubServer()

    /// The stores of one device, connected as in the app.
    @MainActor private final class Device {
        let types: NoteTypeStore
        let timeline: TimelineStore
        let library: LibraryStore
        let repository: NotesRepository

        init(_ server: StubServer, userId: UUID, root: URL? = nil) {
            var move: ((NoteType, NoteType) -> Void)?
            let storage = StubStorage()
            repository = NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
            types = NoteTypeStore(repository: NoteTypeRepository(client: server.client), root: root) { move?($0, $1) }
            library = LibraryStore(repository: repository) { userId }
            timeline = TimelineStore(
                initialNotes: [], repository: repository, outbox: NoteOutbox(root: nil), library: library, noteTypes: types
            ) { userId }
            types.open(for: userId)
            move = { [timeline] in timeline.moveNotes(from: $0, to: $1) }
        }

        func add(_ name: String) throws -> NoteType {
            try #require(types.add(name: name, icon: "leaf", colorHex: "#4E7A66")).noteType
        }
    }

    private func note(_ type: NoteType, daysAgo: Double = 0) -> MockNote {
        MockNote(occurredAt: .now - daysAgo * 86_400, type: type, content: .text(title: "Moved the tomatoes"))
    }

    @Test func namesAreShortAndUsedOnce() throws {
        let store = Device(server, userId: userId).types
        let garden = try #require(store.add(name: "  My \n garden ", icon: "leaf", colorHex: "#4E7A66"))
        #expect(garden.name == "My garden")
        for name in ["", "   ", "MY  GARDEN", "workout", "Reminder", String(repeating: "a", count: 25)] {
            #expect(!store.canUse(name), "\(name)")
        }
        #expect(store.canUse(String(repeating: "a", count: 24)))
        #expect(store.canUse("my Garden", for: garden.id), "Its own name")
        for index in 1..<CustomNoteType.limit { #expect(store.add(name: "Type \(index)", icon: "star", colorHex: "#2F6E8A") != nil) }
        #expect(store.add(name: "One more", icon: "star", colorHex: "#2F6E8A") == nil)
    }

    @Test func aNoteWaitsForItsType() async throws {
        let device = Device(server, userId: userId)
        server.failWrites = true
        let garden = try device.add("Garden")
        let note = note(garden)
        device.timeline.add(note)
        try await waitUntil { !device.timeline.unsavedNoteIds.isEmpty }
        #expect(server.requests.allSatisfy { !$0.isNoteWrite }, "The database would have refused it")

        server.failWrites = false
        device.timeline.retryUnsaved()
        try await server.settle(device.timeline)
        #expect(server.typeName(ofNote: note.id) == "Garden")

        // A device that hasn't heard of the type keeps it on the note.
        let other = Device(server, userId: userId)
        await other.timeline.load(userId: userId)
        #expect(other.timeline.notes.map(\.type) == [garden])
        var edited = try #require(other.timeline.notes.first)
        edited.tags = ["edited"]
        other.timeline.update(edited)
        try await server.settle(other.timeline)
        #expect(server.typeName(ofNote: note.id) == "Garden")
        try await waitUntil { other.types.types.map(\.name) == ["Garden"] }
    }

    @Test func whatWasMadeOfflineSurvivesARestart() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        server.isOffline = true
        let first = Device(server, userId: userId, root: root)
        _ = try first.add("Garden")
        await first.types.sendUnsent()
        first.types.resetForUserChange()
        #expect(first.types.types.isEmpty)

        server.isOffline = false
        let second = Device(server, userId: userId, root: root)
        #expect(second.types.types.map(\.name) == ["Garden"])
        await second.types.load(userId: userId)
        #expect(server.noteTypes.map { $0["display_name"] as? String } == ["Garden"])

        var garden = try #require(second.types.types.first)
        garden.name = "Allotment"
        second.types.update(garden)
        await second.types.sendUnsent()
        #expect(server.noteTypes.first?["display_name"] as? String == "Allotment")
    }

    @Test func removingATypeMovesEveryNoteToGeneral() async throws {
        let device = Device(server, userId: userId)
        let garden = try device.add("Garden")
        let shown = note(garden), old = note(garden, daysAgo: 200), deleted = note(garden), other = note(.meal)
        for note in [shown, old, deleted, other] { device.timeline.add(note) }
        try await server.settle(device.timeline)
        device.timeline.delete(noteId: deleted.id)
        try await server.settle(device.timeline)
        await device.library.load(userId: userId, timeline: device.timeline)

        // One that's still waiting to be sent.
        server.failWrites = true
        let unsent = note(garden)
        device.timeline.add(unsent)
        try await waitUntil { !device.timeline.unsavedNoteIds.isEmpty }
        let id = try #require(device.types.types.first).id
        device.types.remove(id)
        #expect(device.timeline.notes.filter { $0.type == garden }.isEmpty)
        #expect(device.library.note(old.id)?.type == .general)
        await device.types.sendUnsent()
        #expect(server.noteTypes.count == 1, "Couldn't be sent yet")

        server.failWrites = false
        await device.types.retry()
        device.timeline.retryUnsaved()
        try await server.settle(device.timeline)
        try await waitUntil { server.noteTypes.isEmpty }
        for note in [shown, old, deleted, unsent] { #expect(server.typeName(ofNote: note.id) == "general") }
        #expect(server.row(deleted.id)?["deleted_at"] is String, "Still in Recently Deleted")
        #expect(server.typeName(ofNote: other.id) == "meal")
        #expect(device.types.current(garden) == .general, "For a draft that still has it")
    }

    @Test func aTypeRemovedOnAnotherDeviceDoesNotStrandANote() async throws {
        let device = Device(server, userId: userId)
        let garden = try device.add("Garden")
        var note = note(garden)
        device.timeline.add(note)
        try await server.settle(device.timeline)
        server.removeType(try #require(device.types.types.first).id)

        note.tags = ["later"]
        device.timeline.update(note)
        try await server.settle(device.timeline)
        #expect(server.typeName(ofNote: note.id) == "general")
        #expect(server.row(note.id)?["tags"] as? [String] == ["later"])
        #expect(device.timeline.findLoadedNote(by: note.id)?.type == .general)
        #expect(device.types.types.isEmpty)
    }

    @Test func searchAndSuggestionsKnowOwnTypes() throws {
        let garden = try #require(NoteTypeStore.shared.add(name: "Zucchini patch", icon: "leaf", colorHex: "#4E7A66"))
        defer { NoteTypeStore.shared.remove(garden.id) }
        let entries = [note(garden.noteType), note(.meal)].map(LibraryFilter.Entry.init)
        #expect(LibraryFilter(query: "zucchini").results(in: entries).notes.map(\.type) == [garden.noteType])
        #expect(LibraryFilter(query: "meal").results(in: entries).notes.map(\.type) == [.meal])
        #expect(LibraryFilter().results(in: entries).types == [garden.noteType, .meal])
        #expect(LogSuggestions.types(from: [], own: [garden.noteType], limit: 3) == [garden.noteType, .mood, .appointment])
    }
}
