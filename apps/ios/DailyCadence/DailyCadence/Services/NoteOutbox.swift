import Foundation
import OSLog

/// Everything about one note that the server hasn't confirmed yet.
///
/// There is at most one of these per note. Later edits fold into it, so what
/// gets sent is always the latest state and never an out-of-order history.
struct PendingNoteChange: Codable, Equatable {
    /// The note's full content, when content needs writing. `nil` when only
    /// `status` changed.
    var note: MockNote?
    /// `true` until the row exists on the server.
    var needsInsert = false
    /// For generated notes (the next occurrence of a repeating reminder):
    /// if the row already exists, leave it as it is.
    var insertOnlyIfMissing = false
    /// Set once an insert has been sent. After that the row may exist even if
    /// no reply arrived, so deleting the note still has to reach the server.
    var insertAttempted = false
    var status = NoteStatusChange()
    /// New on every local change and never reused, so finishing one save can
    /// tell whether the note changed again while it was being sent.
    var revision = 0

    var isDeletion: Bool { status.deletedAt?.date != nil }

    /// The note as the user should see it: `base` (what the server has, if
    /// anything) with this change on top. `nil` if the user deleted it.
    func applied(to base: MockNote?) -> MockNote? {
        guard !isDeletion, var result = note ?? base else { return nil }
        status.apply(to: &result)
        return result
    }

    /// This change with whatever `earlier` also set. Pinning a note mustn't
    /// make its new text, saved a moment before, look like it never happened.
    func following(_ earlier: PendingNoteChange?) -> PendingNoteChange {
        guard let earlier else { return self }
        var result = self
        result.note = note ?? earlier.note
        result.status = earlier.status
        result.status.merge(status)
        return result
    }
}

/// Changes to the columns saved apart from a note's content: its timestamps
/// and its place among the day's cards. A property that is `nil` is left
/// alone; `.clear` empties the column on the server.
struct NoteStatusChange: Codable, Equatable {
    enum Value: Codable, Equatable {
        case set(Date), clear

        init(_ date: Date?) { self = date.map(Value.set) ?? .clear }

        var date: Date? {
            if case .set(let date) = self { return date }
            return nil
        }
    }

    enum Position: Codable, Equatable {
        case set(Double), clear

        init(_ position: Double?) { self = position.map(Position.set) ?? .clear }

        var value: Double? {
            if case .set(let value) = self { return value }
            return nil
        }
    }

    var completedAt: Value?
    var cancelledAt: Value?
    var pinnedAt: Value?
    var deletedAt: Value?
    var position: Position?

    var isEmpty: Bool { self == NoteStatusChange() }

    mutating func merge(_ newer: NoteStatusChange) {
        completedAt = newer.completedAt ?? completedAt
        cancelledAt = newer.cancelledAt ?? cancelledAt
        pinnedAt = newer.pinnedAt ?? pinnedAt
        deletedAt = newer.deletedAt ?? deletedAt
        position = newer.position ?? position
    }

    func apply(to note: inout MockNote) {
        if let completedAt { note.completedAt = completedAt.date }
        if let cancelledAt { note.cancelledAt = cancelledAt.date }
        if let pinnedAt { note.pinnedAt = pinnedAt.date }
        if let position { note.position = position.value }
    }

    /// Done and cancelled are mutually exclusive, so each one clears the other.
    static func completed(at date: Date = .now) -> Self {
        Self(completedAt: .set(date), cancelledAt: .clear)
    }
    static func cancelled(at date: Date = .now) -> Self {
        Self(completedAt: .clear, cancelledAt: .set(date))
    }
    static let unresolved = Self(completedAt: .clear, cancelledAt: .clear)
    static func pinned(_ isPinned: Bool) -> Self {
        Self(pinnedAt: Value(isPinned ? .now : nil))
    }
    static func positioned(_ position: Double?) -> Self {
        Self(position: Position(position))
    }
    static func deleted(_ isDeleted: Bool) -> Self {
        Self(deletedAt: Value(isDeleted ? .now : nil))
    }
}

/// Holds unsent note changes in memory and on disk, so a note written on the
/// subway survives the app being closed before the signal comes back.
///
/// One file per note under `Application Support/PendingNotes/<user id>/`,
/// removed as soon as the server has the change. Files are kept per user:
/// signing out leaves them for that user's next sign-in, and nobody else's
/// session reads them.
@Observable
final class NoteOutbox {
    @ObservationIgnored private(set) var changes: [UUID: PendingNoteChange] = [:]
    @ObservationIgnored private(set) var userId: UUID?
    /// Changes that couldn't be written to disk (storage full, say). They
    /// only last as long as the app stays open.
    private(set) var unstoredIds: Set<UUID> = []

    /// Between sign-out and the next sign-in. A change that still arrives
    /// then, from an editor saving as it closes, goes to `lastUserId`'s
    /// folder and never to whoever signs in next.
    @ObservationIgnored private(set) var isClosed = false
    @ObservationIgnored private var lastUserId: UUID?
    @ObservationIgnored private var lastRevision = 0

    /// `nil` keeps everything in memory (unit tests, previews).
    private let root: URL?
    /// Serial, so a write and the removal that follows it can't swap places.
    private let queue = DispatchQueue(label: "com.jonsung.DailyCadence.outbox", qos: .utility)
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "NoteOutbox")

    init(root: URL?) { self.root = root }

    static var defaultRoot: URL? {
        guard !DevFlags.isUnitTesting else { return nil }
        return URL.applicationSupportDirectory.appending(path: "PendingNotes", directoryHint: .isDirectory)
    }

    /// Switches to `userId`, reading back anything left from an earlier run.
    /// Changes already made in this session win over the file.
    func open(for userId: UUID) {
        guard self.userId != userId else { return }
        if self.userId != nil { close() }
        self.userId = userId
        isClosed = false
        guard let directory = directory(for: userId) else { return }
        flush()  // a change may still be on its way to the folder
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        for file in files {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  changes[id] == nil else { continue }
            do {
                let change = try PropertyListDecoder().decode(
                    PendingNoteChange.self, from: Data(contentsOf: file)
                )
                changes[id] = change
                lastRevision = max(lastRevision, change.revision)
            } catch {
                // Leave the file: it may hold the only copy of a note.
                log.error("Unreadable pending note \(id): \(error.localizedDescription)")
            }
        }
        // Anything recorded before the user was known has no file yet.
        for (id, change) in changes { write(change, id: id, userId: userId) }
        if !changes.isEmpty { log.info("\(self.changes.count) unsent change(s) for this user") }
    }

    /// Applies `edit` to the note's pending change and saves it to disk.
    func update(_ id: UUID, _ edit: (inout PendingNoteChange) -> Void) {
        guard !isClosed else { return updateAfterClosing(id, edit) }
        var change = changes[id] ?? PendingNoteChange()
        edit(&change)
        lastRevision += 1
        change.revision = lastRevision
        changes[id] = change
        write(change, id: id, userId: userId)
    }

    private func updateAfterClosing(_ id: UUID, _ edit: (inout PendingNoteChange) -> Void) {
        guard let lastUserId, let file = file(for: id, userId: lastUserId) else {
            return log.error("Change to \(id) dropped: nobody is signed in")
        }
        flush()
        var change = (try? Data(contentsOf: file)).flatMap {
            try? PropertyListDecoder().decode(PendingNoteChange.self, from: $0)
        } ?? PendingNoteChange()
        edit(&change)
        lastRevision = max(lastRevision, change.revision) + 1
        change.revision = lastRevision
        write(change, id: id, userId: lastUserId)
    }

    /// Records progress on a change without counting as a new edit.
    func amend(_ id: UUID, _ edit: (inout PendingNoteChange) -> Void) {
        guard var change = changes[id] else { return }
        edit(&change)
        changes[id] = change
        write(change, id: id, userId: userId)
    }

    func remove(_ id: UUID) {
        changes[id] = nil
        if unstoredIds.contains(id) { unstoredIds.remove(id) }
        guard let file = file(for: id, userId: userId) else { return }
        queue.async { try? FileManager.default.removeItem(at: file) }
    }

    /// Forgets the in-memory state on sign-out. Files stay for the next time
    /// this user signs in.
    func close() {
        changes = [:]
        unstoredIds = []
        lastUserId = userId ?? lastUserId
        userId = nil
        isClosed = true
    }

    /// Deletes the user's files too. For account deletion only.
    func erase(userId: UUID) {
        if self.userId == userId { close() }
        if lastUserId == userId { lastUserId = nil }
        guard let folder = root?.appending(path: userId.uuidString.lowercased()) else { return }
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    /// Blocks until queued file work is done. For tests.
    func flush() { queue.sync {} }

    private func directory(for userId: UUID?) -> URL? {
        guard let root, let userId else { return nil }
        return root.appending(path: userId.uuidString.lowercased(), directoryHint: .isDirectory)
    }

    private func file(for id: UUID, userId: UUID?) -> URL? {
        directory(for: userId)?.appending(path: "\(id.uuidString.lowercased()).plist")
    }

    private func write(_ change: PendingNoteChange, id: UUID, userId: UUID?) {
        guard let directory = directory(for: userId), let file = file(for: id, userId: userId) else { return }
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(change)
            queue.async { [log, weak self] in
                var isStored = false
                defer { DispatchQueue.main.async { [isStored] in self?.finishedWriting(id, isStored: isStored) } }
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try data.write(to: file, options: .atomic)
                    isStored = true
                } catch {
                    log.error("Couldn't store pending note \(id): \(error.localizedDescription)")
                }
            }
        } catch {
            log.error("Couldn't encode pending note \(id): \(error.localizedDescription)")
            finishedWriting(id, isStored: false)
        }
    }

    private func finishedWriting(_ id: UUID, isStored: Bool) {
        if isStored {
            if unstoredIds.contains(id) { unstoredIds.remove(id) }
        } else if changes[id] != nil {
            unstoredIds.insert(id)
        }
    }
}
