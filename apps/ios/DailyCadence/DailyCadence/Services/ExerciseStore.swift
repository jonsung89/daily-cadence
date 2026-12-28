import Foundation
import Observation
import OSLog

/// The user's exercises, and when each was last logged. The exercise picker
/// and the progress screens read from here.
///
/// A copy is kept on disk, so a workout can be logged in a gym without a
/// signal. An exercise added there is usable at once and sent when the
/// connection is back.
///
/// **Lifecycle**
/// - `open(for:)` reads the copy at sign-in. No network.
/// - `load(userId:)` fetches, the first time a workout surface needs it, so
///   people who don't lift never pay for it.
/// - `resetForUserChange()` clears memory on sign-out. Only exercises that
///   haven't been sent stay on disk, for that user's next sign-in.
@Observable
@MainActor
final class ExerciseStore {
    static let shared = ExerciseStore(root: ExerciseStore.defaultRoot)

    /// Live catalog, alphabetical. Source of truth for the picker list.
    private(set) var exercises: [Exercise] = []

    /// Each exercise's top set on the last day it was logged.
    private(set) var lastLogged: [UUID: ExerciseLastLogged] = [:]

    /// True once the list has been fetched this session.
    private(set) var hasLoaded = false

    /// Set when a saved workout changes what "last logged" should say.
    @ObservationIgnored private var isStale = false

    /// Whether a screen that shows the catalog should fetch it.
    var needsLoad: Bool { !hasLoaded || isStale }

    func markStale() { isStale = true }

    /// True while `load` is in flight. Drives the picker's loading row.
    private(set) var isLoading = false
    private(set) var loadFailed = false

    /// Exercises the server doesn't have yet.
    private(set) var unsentIds: Set<UUID> = []
    /// Ids given out here for an exercise the server already had, and the id
    /// it has there. A workout that's still open can hold an old one.
    @ObservationIgnored private var replacedIds: [UUID: UUID] = [:]

    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var isSending = false

    private let repository: ExerciseRepository
    /// `nil` keeps nothing on disk (unit tests, previews).
    private let root: URL?
    private let relink: ((_ old: UUID, _ new: UUID) -> Void)?
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ExerciseStore")

    init(
        repository: ExerciseRepository? = nil,
        root: URL? = nil,
        relink: ((_ old: UUID, _ new: UUID) -> Void)? = nil
    ) {
        self.repository = repository ?? .shared
        self.root = root
        self.relink = relink
    }

    // MARK: - Copy on disk

    private struct Saved: Codable {
        var exercises: [Exercise]
        var lastLogged: [UUID: ExerciseLastLogged]
        var unsentIds: Set<UUID>
        var replacedIds: [UUID: UUID]
    }

    static var defaultRoot: URL? {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard NSClassFromString("XCTestCase") == nil, !isPreview else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Exercises", directoryHint: .isDirectory)
    }

    private func file(_ userId: UUID) -> URL? {
        root?.appending(path: "\(userId.uuidString.lowercased()).plist")
    }

    /// Fills the list from the last session. Does nothing for a user whose
    /// list is already open.
    func open(for userId: UUID) {
        guard self.userId != userId else { return }
        // Never one person's exercises under another's account.
        if self.userId != nil { resetForUserChange() }
        self.userId = userId
        guard let file = file(userId), let data = try? Data(contentsOf: file) else { return }
        do {
            let saved = try PropertyListDecoder().decode(Saved.self, from: data)
            exercises = saved.exercises
            lastLogged = saved.lastLogged
            unsentIds = saved.unsentIds
            replacedIds = saved.replacedIds
        } catch {
            log.error("Unreadable exercise list: \(error.localizedDescription)")
        }
        if !unsentIds.isEmpty { Task { await sendUnsent() } }
    }

    private func save() {
        guard let userId, let file = file(userId) else { return }
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(Saved(
                exercises: exercises, lastLogged: lastLogged, unsentIds: unsentIds, replacedIds: replacedIds
            )).write(to: file, options: .atomic)
        } catch {
            log.error("Couldn't store the exercise list: \(error.localizedDescription)")
        }
    }

    func resetForUserChange() {
        if let userId {
            exercises.removeAll { !unsentIds.contains($0.id) }
            lastLogged = [:]
            if exercises.isEmpty, replacedIds.isEmpty { erase(userId: userId) } else { save() }
        }
        userId = nil
        exercises = []
        lastLogged = [:]
        unsentIds = []
        replacedIds = [:]
        hasLoaded = false
        isStale = false
        isLoading = false
        loadFailed = false
        log.info("Reset for user change")
    }

    /// Deletes the user's list from this device.
    func erase(userId: UUID) {
        if self.userId == userId {
            exercises = []
            lastLogged = [:]
            unsentIds = []
            replacedIds = [:]
        }
        if let file = file(userId) { try? FileManager.default.removeItem(at: file) }
    }

    // MARK: - Loading

    /// Fetches the list. A failure to read "last logged" only costs captions;
    /// the list itself is what the picker needs.
    func load(userId: UUID) async {
        open(for: userId)
        if isLoading { return }
        isLoading = true
        isStale = false
        defer { isLoading = false }
        let started = Date.now
        let unsent = unsentIds
        do {
            async let catalogTask = repository.fetchAll(userId: userId)
            async let lastLoggedTask = try? repository.fetchLastLogged(userId: userId)
            let fetched = try await catalogTask
            let logged = await lastLoggedTask
            guard self.userId == userId else { return }
            show(fetched, startedAt: started, unsentThen: unsent)
            if let logged { lastLogged = logged }
            hasLoaded = true
            loadFailed = false
            save()
            log.info("Loaded \(self.exercises.count) exercises")
        } catch is CancellationError {
            isStale = true
            log.debug("ExerciseStore.load cancelled")
        } catch {
            isStale = true
            loadFailed = !Task.isCancelled
            log.error("ExerciseStore.load failed: \(error.localizedDescription)")
        }
        await sendUnsent()
    }

    /// Replaces the list with the server's, keeping what it doesn't have yet
    /// and what it got after answering.
    private func show(_ fetched: [Exercise], startedAt: Date, unsentThen: Set<UUID>) {
        let known = Set(fetched.map(\.id))
        let local = exercises.filter { !known.contains($0.id) && (unsentIds.union(unsentThen).contains($0.id) || $0.createdAt >= startedAt) }
        exercises = fetched
        for exercise in local {
            // Added on another device under the same name in the meantime.
            if let same = existing(named: exercise.name) {
                replace(exercise.id, with: same)
            } else {
                exercises.append(exercise)
            }
        }
        unsentIds.subtract(known)
        sort()
    }

    private func sort() {
        exercises.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Adding

    /// Adds an exercise, or returns the one that already has this name. It
    /// can be logged at once; the server hears about it in the background.
    @discardableResult
    func add(name: String, muscleGroups: [MuscleGroup]) -> Exercise {
        if let existing = existing(named: name) { return existing }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let exercise = Exercise(
            id: UUID(), name: String(trimmed.prefix(Exercise.maxNameLength)), muscleGroups: muscleGroups, createdAt: .now
        )
        exercises.append(exercise)
        sort()
        unsentIds.insert(exercise.id)
        save()
        Task { await sendUnsent() }
        return exercise
    }

    /// Sends what the server doesn't have. What fails stays for the next try:
    /// when the list loads, the network returns or the app is opened.
    func sendUnsent() async {
        guard let userId, !isSending else { return }
        isSending = true
        defer { isSending = false }
        var tried: Set<UUID> = []
        while let exercise = exercises.first(where: { unsentIds.contains($0.id) && !tried.contains($0.id) }) {
            tried.insert(exercise.id)
            do {
                let saved = try await repository.create(
                    id: exercise.id, name: exercise.name, muscleGroups: exercise.muscleGroups, userId: userId
                )
                guard self.userId == userId else { return }
                if saved.id == exercise.id {
                    unsentIds.remove(exercise.id)
                } else {
                    replace(exercise.id, with: saved)
                }
                save()
            } catch {
                log.error("Couldn't send an exercise, kept for later: \(error.localizedDescription)")
            }
            guard self.userId == userId else { return }
        }
    }

    // MARK: - Exercises that were already there

    private func replace(_ old: UUID, with exercise: Exercise) {
        exercises.removeAll { $0.id == old }
        if !exercises.contains(where: { $0.id == exercise.id }) {
            exercises.append(exercise)
            sort()
        }
        unsentIds.remove(old)
        replacedIds[old] = exercise.id
        if let relink { relink(old, exercise.id) } else { TimelineStore.shared.relinkExercise(from: old, to: exercise.id) }
    }

    /// `note` with every exercise under the id the server knows it by.
    func withCurrentIds(_ note: MockNote) -> MockNote {
        guard !replacedIds.isEmpty, !note.workoutEntries.isEmpty else { return note }
        var note = note
        for index in note.workoutEntries.indices {
            guard let id = note.workoutEntries[index].exerciseId, let current = replacedIds[id] else { continue }
            note.workoutEntries[index].exerciseId = current
        }
        return note
    }

    // MARK: - Finding

    /// The user's own exercises that match.
    func search(_ query: String, group: MuscleGroup?) -> [Exercise] {
        Self.matching(exercises, query, group)
    }

    /// Common exercises that match and aren't in the user's list.
    func suggestions(_ query: String, group: MuscleGroup?) -> [Exercise] {
        let own = Set(exercises.map { Exercise.canonicalName($0.name) })
        return Self.matching(StarterExercises.all, query, group).filter { !own.contains(Exercise.canonicalName($0.name)) }
    }

    /// Every word has to be somewhere in the name. "bench incline" and
    /// "pull up" find "Incline Bench Press" and "Pull-Up".
    private static func matching(_ list: [Exercise], _ query: String, _ group: MuscleGroup?) -> [Exercise] {
        let words = query.split { !$0.isLetter && !$0.isNumber }
        return list.filter { exercise in
            (group.map(exercise.muscleGroups.contains) ?? true)
                && words.allSatisfy { exercise.name.localizedStandardContains($0) }
        }
    }

    private func existing(named name: String) -> Exercise? {
        let canonical = Exercise.canonicalName(name)
        return exercises.first { Exercise.canonicalName($0.name) == canonical }
    }

    /// Whether typing this name should offer to create it.
    func canCreate(_ name: String) -> Bool {
        let canonical = Exercise.canonicalName(name)
        return !canonical.isEmpty && canonical.count <= Exercise.maxNameLength
            && !(exercises + StarterExercises.all).contains { Exercise.canonicalName($0.name) == canonical }
    }
}
