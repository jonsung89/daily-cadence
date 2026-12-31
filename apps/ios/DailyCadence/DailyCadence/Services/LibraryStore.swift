import Foundation
import Observation
import OSLog
import UIKit

/// Every note the user has, newest first, for Library's search and filters.
///
/// All of them are loaded, not a page at a time, so typing narrows the list at
/// once. Photos and videos stay on the server until a card asks for them,
/// which keeps a note to a few hundred bytes.
///
/// A copy of the list is kept on disk, so Library, and any day on Today, can
/// be read without a connection. It's refreshed once per launch and then
/// follows this device's changes. It goes away on sign-out.
@Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var entries: [LibraryFilter.Entry] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var loadFailed = false

    @ObservationIgnored private var loadedAt: Date?
    /// The list changed since the copy on disk was written.
    @ObservationIgnored private var isCopyOutdated = false
    /// `nil` keeps no copy (unit tests, previews).
    private let root: URL?
    private let repository: NotesRepository
    private let currentUserId: () -> UUID?
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "LibraryStore")

    init(
        repository: NotesRepository = .shared,
        root: URL? = LibraryStore.defaultRoot,
        currentUserId: @escaping () -> UUID? = { AuthStore.shared.currentUserId }
    ) {
        self.repository = repository
        self.root = root
        self.currentUserId = currentUserId
    }

    /// Fetches unless it was done a moment ago. What's here stays on screen
    /// meanwhile: this device's own changes are already in it, and only
    /// another device can have added more.
    func load(
        userId: UUID, force: Bool = false, maxAge: TimeInterval = 60, timeline: TimelineStore? = nil
    ) async {
        if isLoading { return }
        if !force, let loadedAt, loadedAt > .now - maxAge { return }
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
            isCopyOutdated = true
        } catch is CancellationError {
            log.debug("load cancelled")
        } catch {
            loadFailed = !Task.isCancelled
            log.error("load failed: \(error.localizedDescription)")
            if currentUserId() == userId { openOfflineCopy(userId: userId, timeline: timeline) }
        }
    }

    // MARK: - Offline copy

    private struct OfflineCopy: Codable {
        var savedAt: Date
        var notes: [MockNote]
    }

    nonisolated static var defaultRoot: URL? {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard NSClassFromString("XCTestCase") == nil, !isPreview else { return nil }
        return URL.applicationSupportDirectory.appending(path: "OfflineNotes", directoryHint: .isDirectory)
    }

    private func copyURL(_ userId: UUID) -> URL? {
        root?.appending(path: "\(userId.uuidString.lowercased()).plist")
    }

    /// Fills the list from the copy on disk, unless something is loaded.
    func openOfflineCopy(userId: UUID, timeline: TimelineStore? = nil) {
        guard !hasLoaded, let url = copyURL(userId), let data = try? Data(contentsOf: url) else { return }
        do {
            let copy = try PropertyListDecoder().decode(OfflineCopy.self, from: data)
            entries = (timeline ?? .shared).withLocalChanges(copy.notes, fetchedAt: copy.savedAt)
                .sorted { Self.isNewer($0, $1) }
                .map { LibraryFilter.Entry($0) }
            hasLoaded = true
            log.info("Showing \(copy.notes.count) notes saved \(copy.savedAt)")
        } catch {
            // Only a copy. The next successful load replaces it.
            log.error("Unreadable offline copy: \(error.localizedDescription)")
        }
    }

    /// Writes the copy if anything changed. Called as the app leaves the
    /// foreground, where encoding years of notes can't make it stutter.
    func saveOfflineCopy(userId: UUID) {
        guard hasLoaded, isCopyOutdated, let url = copyURL(userId) else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "Offline notes")
        defer { UIApplication.shared.endBackgroundTask(task) }
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let copy = OfflineCopy(savedAt: .now, notes: entries.compactMap { $0.note.withoutFileData })
            var folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // It can be fetched again, so it needn't take up iCloud backup.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try encoder.encode(copy).write(to: url, options: .atomic)
            isCopyOutdated = false
        } catch {
            log.error("Couldn't write offline copy: \(error.localizedDescription)")
        }
    }

    func eraseOfflineCopy(userId: UUID) {
        if let url = copyURL(userId) { try? FileManager.default.removeItem(at: url) }
    }

    /// Notes in the list that belong to `interval`.
    func notes(in interval: DateInterval) -> [MockNote] {
        entries.map(\.note).filter { note in
            guard let date = note.occurredAt else { return false }
            return date >= interval.start && date < interval.end
        }
    }

    // MARK: - Following changes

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
        isCopyOutdated = true
    }

    /// Follows a type that was removed.
    func moveNotes(from old: NoteType, to new: NoteType) {
        guard entries.contains(where: { $0.note.type == old }) else { return }
        entries = entries.map { entry in
            guard entry.note.type == old else { return entry }
            var note = entry.note
            note.type = new
            return LibraryFilter.Entry(note)
        }
        isCopyOutdated = true
    }

    func remove(_ id: UUID) {
        isCopyOutdated = true
        entries.removeAll { $0.id == id }
    }

    func resetForUserChange() {
        entries = []
        hasLoaded = false
        loadFailed = false
        loadedAt = nil
        isCopyOutdated = false
    }

    private static func isNewer(_ a: MockNote, _ b: MockNote) -> Bool {
        (a.occurredAt ?? .distantPast) > (b.occurredAt ?? .distantPast)
    }
}

private extension MockNote {
    /// The note without photo and video bytes, which are many times its size
    /// and can be fetched again. `nil` while one is still uploading: the copy
    /// would have neither its bytes nor its address, and the note could never
    /// be saved from it. `NoteOutbox` has that note.
    var withoutFileData: MockNote? {
        let payloads = [mediaPayload].compactMap(\.self) + textBodyBlocks.compactMap { block in
            if case .media(let payload, _) = block.kind { return payload }
            return nil
        }
        guard payloads.allSatisfy({ $0.ref != nil }) else { return nil }
        var note = self
        switch content {
        case .media(let payload):
            note.content = .media(payload.withoutFileData)
        case .text(let title, let body):
            note.content = .text(title: title, body: body.map { block in
                guard case .media(let payload, let size) = block.kind else { return block }
                return TextBlock(id: block.id, kind: .media(payload.withoutFileData, size: size))
            })
        case .stat, .list, .quote:
            break
        }
        if case .image = background {
            note.background = nil
            note.unreadColumns.insert(.background)
        }
        return note
    }
}

private extension MediaPayload {
    var withoutFileData: MediaPayload {
        MediaPayload(
            kind: kind, aspectRatio: aspectRatio, caption: caption, capturedAt: capturedAt,
            ref: ref, posterRef: posterRef, thumbnailRef: thumbnailRef
        )
    }
}
