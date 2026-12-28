import Foundation
import Observation
import OSLog

/// In-memory cache of the user's exercise catalog + per-exercise
/// last-logged info, backed by `ExerciseRepository`. The exercise picker
/// (workout editor) and the progression screens read from here.
///
/// **Lifecycle** — mirrors `DayMarkStore`:
/// - `load(userId:)` bulk-fetches catalog + last-logged captions; called
///   lazily the first time a workout surface needs it (not on app launch —
///   non-lifters never pay the fetch).
/// - `create` awaits the INSERT (the picker needs the new row's id before
///   it can append an entry), then splices the result into the cache.
/// - `resetForUserChange()` wipes state on sign-out/switch.
@Observable
@MainActor
final class ExerciseStore {
    static let shared = ExerciseStore()

    /// Live catalog, alphabetical. Source of truth for the picker list.
    private(set) var exercises: [Exercise] = []

    /// Most recent logged set info per exercise id — "Last: Mar 15 ·
    /// 225 lb × 5" captions in the picker.
    private(set) var lastLogged: [UUID: ExerciseLastLogged] = [:]

    /// True once the initial bulk fetch completed this session.
    private(set) var hasLoaded = false

    /// Set when a saved workout changes what "last logged" should say.
    @ObservationIgnored private var isStale = false

    /// Whether a screen that shows the catalog should fetch it.
    var needsLoad: Bool { !hasLoaded || isStale }

    func markStale() { isStale = true }

    /// True while `load` is in flight — drives the picker's loading row.
    private(set) var isLoading = false

    /// Last failure message from `load` / `create`. Cleared on success.
    private(set) var lastError: String?

    private let repository: ExerciseRepository
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ExerciseStore")

    /// Optional-with-fallback instead of a `.shared` default argument:
    /// default-arg thunks evaluate nonisolated, and `.shared` is
    /// MainActor under the module's default isolation — resolving in
    /// the (MainActor) init body keeps Swift 6 happy.
    init(repository: ExerciseRepository? = nil) {
        self.repository = repository ?? .shared
    }

    func resetForUserChange() {
        exercises = []
        lastLogged = [:]
        hasLoaded = false
        isLoading = false
        lastError = nil
        log.info("Reset for user change")
    }

    /// Bulk load. Catalog and last-logged fetches run concurrently; a
    /// last-logged failure degrades to missing captions rather than
    /// failing the whole load (the catalog is the part the picker can't
    /// work without).
    func load(userId: UUID) async {
        if isLoading { return }
        isLoading = true
        isStale = false
        defer { isLoading = false }
        do {
            async let catalogTask = repository.fetchAll(userId: userId)
            async let lastLoggedTask = try? repository.fetchLastLogged(userId: userId)
            exercises = try await catalogTask
            lastLogged = (await lastLoggedTask) ?? [:]
            hasLoaded = true
            lastError = nil
            log.info("Loaded \(self.exercises.count) exercises")
        } catch is CancellationError {
            isStale = true
            log.debug("ExerciseStore.load cancelled")
        } catch {
            isStale = true
            lastError = error.localizedDescription
            log.error("ExerciseStore.load failed: \(error.localizedDescription)")
        }
    }

    /// Find-or-create by name. Returns the existing row on a
    /// case-insensitive name match (client-side check first, DB unique
    /// index as the race backstop inside `repository.create`).
    func createOrExisting(name: String, muscleGroups: [MuscleGroup], userId: UUID) async throws -> Exercise {
        let canonical = Exercise.canonicalName(name)
        if let existing = exercises.first(where: { Exercise.canonicalName($0.name) == canonical }) {
            return existing
        }
        let created = try await repository.create(name: name, muscleGroups: muscleGroups, userId: userId)
        // Splice into the cache alphabetically (unless the race backstop
        // returned a row we somehow already had).
        if !exercises.contains(where: { $0.id == created.id }) {
            exercises.append(created)
            exercises.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        lastError = nil
        return created
    }

    /// Case-insensitive substring search over the cached catalog,
    /// optionally filtered to a muscle group.
    func search(_ query: String, group: MuscleGroup?) -> [Exercise] {
        var result = exercises
        if let group {
            result = result.filter { $0.muscleGroups.contains(group) }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        }
        return result
    }

    /// True when no live exercise matches the typed name exactly
    /// (case-insensitive) — drives the picker's "Create '<name>'" row.
    func hasExactMatch(for name: String) -> Bool {
        let canonical = Exercise.canonicalName(name)
        guard !canonical.isEmpty else { return true }
        return exercises.contains { Exercise.canonicalName($0.name) == canonical }
    }
}
