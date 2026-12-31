import Foundation
import Observation
import OSLog

/// The note types the user made. `NoteType` reads their names and looks from
/// here.
///
/// Works like `ExerciseStore`: a copy on disk is there at launch, changes show
/// at once, and what the server hasn't got yet is kept and tried again. A
/// note can't be saved before its type, so `TimelineStore` calls `ensureSent`
/// first.
@Observable
@MainActor
final class NoteTypeStore {
    static let shared = NoteTypeStore(root: defaultRoot)

    private enum Unsent: String, Codable { case create, edit }

    private struct Saved: Codable {
        var types: [CustomNoteType] = []
        var unsent: [UUID: Unsent] = [:]
        var unsentRemovals: Set<UUID> = []
        var moved: [UUID: NoteType] = [:]
    }

    /// Oldest first.
    private(set) var types: [CustomNoteType] = []
    private(set) var hasLoaded = false

    /// What the server doesn't have yet.
    private var unsent: [UUID: Unsent] = [:]
    private var unsentRemovals: Set<UUID> = []
    /// Types that are gone, and the one their notes have now. Kept for good:
    /// a draft or an unsent note from long ago may still have the old one.
    private var moved: [UUID: NoteType] = [:]

    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var lastError: (any Error)?
    /// Unknown types that were already asked for.
    @ObservationIgnored private var lookedUp: Set<UUID> = []

    private let repository: NoteTypeRepository
    /// `nil` keeps nothing on disk (unit tests, previews).
    private let root: URL?
    private let moveNotes: ((_ old: NoteType, _ new: NoteType) -> Void)?
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "NoteTypeStore")

    init(
        repository: NoteTypeRepository? = nil, root: URL? = nil,
        moveNotes: ((_ old: NoteType, _ new: NoteType) -> Void)? = nil
    ) {
        self.repository = repository ?? .shared
        self.root = root
        self.moveNotes = moveNotes
    }

    // MARK: - Reading

    var noteTypes: [NoteType] { types.map(\.noteType) }

    func type(_ id: UUID) -> CustomNoteType? { types.first { $0.id == id } }

    /// The type a note should have now: another one if this was removed.
    func current(_ type: NoteType) -> NoteType {
        guard case .custom(let id) = type, let target = moved[id] else { return type }
        return current(target)
    }

    func current(_ note: MockNote) -> MockNote {
        guard !moved.isEmpty else { return note }
        var note = note
        note.type = current(note.type)
        return note
    }

    var canAdd: Bool { types.count < CustomNoteType.limit }

    /// Whether another type, one of the user's or a built-in one, has this
    /// name.
    func isTaken(_ name: String, except id: UUID? = nil) -> Bool {
        let name = CustomNoteType.canonicalName(name)
        return CustomNoteType.builtInNames.contains(name)
            || types.contains { $0.id != id && CustomNoteType.canonicalName($0.name) == name }
    }

    func canUse(_ name: String, for id: UUID? = nil) -> Bool {
        (1...CustomNoteType.maxNameLength).contains(CustomNoteType.cleaned(name).count) && !isTaken(name, except: id)
    }

    // MARK: - Copy on disk

    private static var defaultRoot: URL? {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard !DevFlags.isUnitTesting, !isPreview else { return nil }
        return URL.applicationSupportDirectory.appending(path: "NoteTypes", directoryHint: .isDirectory)
    }

    private func file(_ userId: UUID) -> URL? { root?.appending(path: "\(userId.uuidString.lowercased()).plist") }

    /// Shows the types from the last session. No network, except to send what
    /// was left.
    func open(for userId: UUID) {
        guard self.userId != userId else { return }
        if self.userId != nil { resetForUserChange() }
        self.userId = userId
        guard let file = file(userId), let data = try? Data(contentsOf: file) else { return }
        do {
            let saved = try PropertyListDecoder().decode(Saved.self, from: data)
            (types, unsent, unsentRemovals, moved) = (saved.types, saved.unsent, saved.unsentRemovals, saved.moved)
        } catch {
            log.error("Unreadable note types: \(error.localizedDescription)")
        }
        if hasUnsent { Task { await sendUnsent() } }
    }

    private func save() {
        guard let userId, let file = file(userId) else { return }
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(Saved(types: types, unsent: unsent, unsentRemovals: unsentRemovals, moved: moved))
                .write(to: file, options: .atomic)
        } catch {
            log.error("Couldn't store the note types: \(error.localizedDescription)")
        }
    }

    /// Clears memory on sign-out. Only what wasn't sent stays on disk, and
    /// where the notes of removed types went.
    func resetForUserChange() {
        if let userId {
            types.removeAll { unsent[$0.id] == nil }
            if types.isEmpty, unsentRemovals.isEmpty, moved.isEmpty { erase(userId: userId) } else { save() }
        }
        clear()
        userId = nil
    }

    /// Deletes the user's copy from this device. Account deletion only.
    func erase(userId: UUID) {
        if self.userId == userId { clear() }
        if let file = file(userId) { try? FileManager.default.removeItem(at: file) }
    }

    private func clear() {
        sending?.cancel()
        sending = nil
        (types, unsent, unsentRemovals, moved, lookedUp) = ([], [:], [], [:], [])
        (hasLoaded, lastError) = (false, nil)
    }

    // MARK: - Loading

    @discardableResult
    func load(userId: UUID) async -> Bool {
        open(for: userId)
        let started = Date.now
        let unsentThen = unsent
        do {
            let fetched = try await repository.fetchAll(userId: userId)
            guard self.userId == userId else { return false }
            show(fetched, startedAt: started, unsentThen: unsentThen)
            hasLoaded = true
            save()
        } catch {
            log.error("Couldn't load note types: \(error.localizedDescription)")
            return false
        }
        await sendUnsent()
        return true
    }

    private func show(_ fetched: [CustomNoteType], startedAt: Date, unsentThen: [UUID: Unsent]) {
        let known = Set(fetched.map(\.id))
        let local = types
        types = fetched.filter { moved[$0.id] == nil }.map { type in
            // Changed here since, or while this was on its way.
            guard unsent[type.id] != nil || unsentThen[type.id] != nil else { return type }
            return local.first { $0.id == type.id } ?? type
        }
        for type in local where !known.contains(type.id) {
            let isNew = unsentThen[type.id].map { $0 == .create } ?? (type.createdAt >= startedAt)
            if !isNew {
                // Removed on another device.
                forget(type.id, movingTo: .general)
            } else if unsent[type.id] == .create, let same = types.first(where: {
                CustomNoteType.canonicalName($0.name) == CustomNoteType.canonicalName(type.name)
            }) {
                // Added on another device under the same name in the meantime.
                forget(type.id, movingTo: same.noteType)
            } else {
                types.append(type)
            }
        }
    }

    /// Loads once more if a note has a type that isn't here, like one just
    /// made on another device.
    func lookUp(_ noteTypes: some Sequence<NoteType>) async {
        guard let userId else { return }
        let missing = noteTypes.compactMap { type -> UUID? in
            guard case .custom(let id) = type, self.type(id) == nil, moved[id] == nil, !lookedUp.contains(id) else { return nil }
            return id
        }
        guard !missing.isEmpty else { return }
        lookedUp.formUnion(missing)
        if await !load(userId: userId), self.userId == userId { lookedUp.subtract(missing) }
    }

    /// When the network is back or the app is opened.
    func retry() async {
        guard let userId else { return }
        if hasLoaded { await sendUnsent() } else { await load(userId: userId) }
    }

    // MARK: - Changing

    /// Adds a type, ready to use at once. `nil` if the name can't be used or
    /// there are too many already.
    @discardableResult
    func add(name: String, icon: String, colorHex: String) -> CustomNoteType? {
        guard canAdd, canUse(name) else { return nil }
        let type = CustomNoteType(id: UUID(), name: CustomNoteType.cleaned(name), icon: icon, colorHex: colorHex)
        types.append(type)
        unsent[type.id] = .create
        saveAndSend()
        return type
    }

    func update(_ type: CustomNoteType) {
        guard let index = types.firstIndex(where: { $0.id == type.id }), canUse(type.name, for: type.id) else { return }
        var type = type
        type.name = CustomNoteType.cleaned(type.name)
        guard types[index] != type else { return }
        types[index] = type
        if unsent[type.id] == nil { unsent[type.id] = .edit }
        saveAndSend()
    }

    /// Takes a type away. Its notes move to General.
    func remove(_ id: UUID) {
        guard type(id) != nil else { return }
        unsentRemovals.insert(id)
        forget(id, movingTo: .general)
        saveAndSend()
    }

    private func forget(_ id: UUID, movingTo target: NoteType) {
        types.removeAll { $0.id == id }
        unsent[id] = nil
        moved[id] = target
        let old = NoteType.custom(id)
        if let moveNotes { return moveNotes(old, target) }
        TimelineStore.shared.moveNotes(from: old, to: target)
        if NoteDraftStore.shared.selectedType == old { NoteDraftStore.shared.selectedType = target }
    }

    // MARK: - Sending

    private var hasUnsent: Bool { !unsent.isEmpty || !unsentRemovals.isEmpty }

    private func saveAndSend() {
        save()
        Task { await sendUnsent() }
    }

    /// Makes sure the server has a type before a note that uses it.
    func ensureSent(_ type: NoteType, userId: UUID) async throws {
        guard case .custom(let id) = type else { return }
        open(for: userId)
        // Twice, because the first may join a round that already failed.
        for _ in 0..<2 where unsent[id] == .create { await sendUnsent() }
        if unsent[id] == .create { throw lastError ?? URLError(.notConnectedToInternet) }
    }

    /// The type to save a note with after the server didn't know its own. The
    /// same one when that wasn't the problem.
    func replacement(for type: NoteType, userId: UUID) async -> NoteType {
        guard case .custom(let id) = type, await load(userId: userId), self.type(id) == nil else { return current(type) }
        if moved[id] == nil {
            forget(id, movingTo: .general)
            save()
        }
        return current(type)
    }

    /// Sends what the server doesn't have. What fails stays for the next try.
    func sendUnsent() async {
        if let sending { return await sending.value }
        guard let userId, hasUnsent else { return }
        let task = Task {
            await send(userId: userId)
            if !Task.isCancelled { sending = nil }
        }
        sending = task
        await task.value
    }

    private func send(userId: UUID) async {
        var failed: Set<UUID> = []
        while let type = types.first(where: { unsent[$0.id] != nil && !failed.contains($0.id) }) {
            do {
                if unsent[type.id] == .create {
                    try await repository.create(type, userId: userId)
                } else {
                    try await repository.update(type)
                }
                guard isCurrent(userId) else { return }
                if let now = self.type(type.id) {
                    // Edited while it was being sent: it goes again.
                    unsent[type.id] = now == type ? nil : .edit
                } else {
                    // Merged with another one meanwhile, so its row is spare.
                    unsentRemovals.insert(type.id)
                }
                save()
            } catch {
                guard isCurrent(userId) else { return }
                failed.insert(type.id)
                lastError = error
                log.error("Couldn't send a note type, kept for later: \(error.localizedDescription)")
            }
        }
        failed = []
        while let id = unsentRemovals.first(where: { !failed.contains($0) }) {
            do {
                try await repository.remove(id, movingNotesTo: current(.custom(id)))
                guard isCurrent(userId) else { return }
                unsentRemovals.remove(id)
                save()
            } catch {
                guard isCurrent(userId) else { return }
                failed.insert(id)
                log.error("Couldn't remove a note type, kept for later: \(error.localizedDescription)")
            }
        }
    }

    private func isCurrent(_ userId: UUID) -> Bool { self.userId == userId && !Task.isCancelled }
}
