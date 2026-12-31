import Foundation
import Observation
import OSLog
import UIKit

/// What was in the note editor when the app was last left.
struct SavedDraft: Codable, Identifiable {
    let id: UUID
    var contents: NoteDraftStore.Contents
    /// The note being edited, or `nil` for a new one.
    var original: MockNote?
    /// "New workout" or "New reminder", for a note started from those.
    var navTitle: String?
    /// The date the note would have been saved with.
    var defaultDate: Date
    var savedAt = Date.now
}

/// Keeps what's in the note editor on disk while the app is in the
/// background, where iOS may close it without asking.
///
/// One file per open editor under `Application Support/Drafts/<user id>/`,
/// removed when the note is saved or discarded. On the next launch:
/// - an edit to an existing note is saved, as swiping the editor away does
/// - a plain new note goes back to `NoteDraftStore.shared`
/// - every new note is listed in `unfinished`, for Today to offer
@Observable
final class DraftStorage {
    static let shared = DraftStorage(root: defaultRoot)

    /// The plain new note. There's only ever one, see `NoteDraftStore.shared`.
    static let sharedDraftId = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    /// New notes left over from an earlier run, most recent first.
    private(set) var unfinished: [SavedDraft] = []

    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var written: [UUID: NoteDraftStore.Contents] = [:]
    /// `nil` keeps nothing (unit tests, previews).
    private let root: URL?
    /// Serial, so a write and the removal that follows it can't swap places.
    private let queue = DispatchQueue(label: "com.jonsung.DailyCadence.drafts", qos: .userInitiated)
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "DraftStorage")

    init(root: URL?) { self.root = root }

    private static var defaultRoot: URL? {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard !DevFlags.isUnitTesting, !isPreview else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Drafts", directoryHint: .isDirectory)
    }

    /// Picks up what an earlier run left for this user. Does nothing when
    /// they're already the current one.
    func open(for userId: UUID, draft: NoteDraftStore = .shared, timeline: TimelineStore = .shared) {
        guard self.userId != userId else { return }
        self.userId = userId
        unfinished = []
        written = [:]
        timeline.openOutbox(for: userId)  // a finished edit goes there
        flush()
        for saved in read(userId: userId) {
            if let original = saved.original {
                finishEdit(saved, of: original, timeline: timeline)
                remove(saved.id, userId: userId)
                continue
            }
            if saved.id == Self.sharedDraftId {
                // Something typed since the app opened wins.
                guard draft.isEmpty else { continue }
                draft.restore(saved)
            }
            unfinished.append(saved)
        }
        unfinished.sort { $0.savedAt > $1.savedAt }
    }

    private func finishEdit(_ saved: SavedDraft, of original: MockNote, timeline: TimelineStore) {
        let before = NoteDraftStore(), after = NoteDraftStore()
        before.populate(from: original)
        after.contents = saved.contents
        guard after.snapshot != before.snapshot,
              let note = after.makeNote(from: original, defaultDate: saved.defaultDate) else { return }
        log.info("Saving an edit left open: \(original.id)")
        timeline.update(note, replacing: original, goals: after.goals)
    }

    /// Writes a draft, unless it's already stored as it is.
    func save(_ draft: SavedDraft, userId: UUID) {
        guard written[draft.id] != draft.contents, let file = file(draft.id, userId: userId) else { return }
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(draft)
            written[draft.id] = draft.contents
            // The app is on its way to the background. Ask for time to finish.
            let task = UIApplication.shared.beginBackgroundTask(withName: "Keep draft")
            queue.async { [log] in
                do {
                    try FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true
                    )
                    try data.write(to: file, options: .atomic)
                } catch {
                    log.error("Couldn't store draft: \(error.localizedDescription)")
                }
                DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) }
            }
        } catch {
            log.error("Couldn't encode draft: \(error.localizedDescription)")
        }
    }

    /// The note was saved or discarded.
    func remove(_ id: UUID, userId: UUID) {
        written[id] = nil
        markOpened(id)
        guard let file = file(id, userId: userId) else { return }
        queue.async { try? FileManager.default.removeItem(at: file) }
    }

    /// The user is back in this draft, so there's nothing to offer. Its file
    /// stays until the note is saved or discarded.
    func markOpened(_ id: UUID) {
        if unfinished.contains(where: { $0.id == id }) { unfinished.removeAll { $0.id == id } }
    }

    /// Sign-out. Files stay for the next time this user signs in, including
    /// a plain note they had started.
    func close(storing draft: NoteDraftStore = .shared) {
        if let userId, !draft.isEmpty {
            save(SavedDraft(id: Self.sharedDraftId, contents: draft.contents, defaultDate: .now), userId: userId)
        }
        userId = nil
        unfinished = []
        written = [:]
    }

    /// Deletes the user's drafts for good. Account deletion only.
    func erase(userId: UUID) {
        if self.userId == userId {
            self.userId = nil
            unfinished = []
            written = [:]
        }
        guard let folder = folder(userId) else { return }
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    /// Blocks until queued file work is done.
    func flush() { queue.sync {} }

    private func read(userId: UUID) -> [SavedDraft] {
        guard let folder = folder(userId) else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            do {
                return try PropertyListDecoder().decode(SavedDraft.self, from: Data(contentsOf: file))
            } catch {
                // Leave the file: it may hold the only copy of a note.
                log.error("Unreadable draft: \(error.localizedDescription)")
                return nil
            }
        }
    }

    private func folder(_ userId: UUID) -> URL? {
        root?.appending(path: userId.uuidString.lowercased(), directoryHint: .isDirectory)
    }

    private func file(_ id: UUID, userId: UUID) -> URL? {
        folder(userId)?.appending(path: "\(id.uuidString.lowercased()).plist")
    }
}
