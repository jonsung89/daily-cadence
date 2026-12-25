import Foundation
import Observation
import OSLog

/// Every note the user has, newest first, for Library's search and filters.
///
/// All of them are loaded, not a page at a time, so typing narrows the list at
/// once. Photos and videos stay on the server until a card asks for them,
/// which keeps a note to a few hundred bytes.
@Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var entries: [LibraryFilter.Entry] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var loadFailed = false

    @ObservationIgnored private var loadedAt: Date?
    private let repository: NotesRepository
    private let currentUserId: () -> UUID?
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "LibraryStore")

    init(
        repository: NotesRepository = .shared,
        currentUserId: @escaping () -> UUID? = { AuthStore.shared.currentUserId }
    ) {
        self.repository = repository
        self.currentUserId = currentUserId
    }

    /// Fetches unless it was done a moment ago. What's here stays on screen
    /// meanwhile: this device's own changes are already in it, and only
    /// another device can have added more.
    func load(userId: UUID, force: Bool = false, timeline: TimelineStore? = nil) async {
        if isLoading { return }
        if !force, let loadedAt, loadedAt > .now - 60 { return }
        isLoading = true
        defer { isLoading = false }
        let started = Date.now
        do {
            let fetched = try await repository.fetchAll(userId: userId)
            guard currentUserId() == userId else { return }
            entries = (timeline ?? .shared).withLocalChanges(fetched, fetchedAt: started)
                .sorted(by: Self.isNewer)
                .map(LibraryFilter.Entry.init)
            hasLoaded = true
            loadFailed = false
            loadedAt = started
        } catch is CancellationError {
            log.debug("load cancelled")
        } catch {
            loadFailed = !Task.isCancelled
            log.error("load failed: \(error.localizedDescription)")
        }
    }

    func note(_ id: UUID) -> MockNote? {
        entries.first { $0.id == id }?.note
    }

    /// Keeps the list in step with an edit made anywhere in the app.
    func apply(_ change: PendingNoteChange, to id: UUID) {
        guard hasLoaded else { return }
        let index = entries.firstIndex { $0.id == id }
        let updated = change.applied(to: index.map { entries[$0].note })
        if let index { entries.remove(at: index) }
        if let updated {
            let position = entries.firstIndex { Self.isNewer(updated, $0.note) } ?? entries.endIndex
            entries.insert(.init(updated), at: position)
        }
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    func resetForUserChange() {
        entries = []
        hasLoaded = false
        loadFailed = false
        loadedAt = nil
    }

    private static func isNewer(_ a: MockNote, _ b: MockNote) -> Bool {
        (a.occurredAt ?? .distantPast) > (b.occurredAt ?? .distantPast)
    }
}
