import Foundation
import OSLog
import Supabase

/// CRUD against the `exercises` catalog table + reads over the
/// `workout_sets` view (both added in migration 20260722000001).
///
/// Same shape as `NotesRepository`: pure persistence layer, takes the
/// user's UUID explicitly, no implicit `AuthStore` dependency. UI state
/// lives in `ExerciseStore`.
final class ExerciseRepository {
    static let shared = ExerciseRepository()

    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ExerciseRepository")

    /// Injectable so tests can run the real request code against a stubbed
    /// network. A closure, so creating the repository doesn't touch config.
    private let makeClient: () -> SupabaseClient
    private lazy var client = makeClient()

    init(client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client) {
        makeClient = client
    }

    // MARK: - Catalog CRUD

    /// The user's live (non-deleted) catalog, alphabetical by name.
    func fetchAll(userId: UUID) async throws -> [Exercise] {
        let rows: [ExerciseRow] = try await client
            .from("exercises")
            .select()
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .order("name", ascending: true)
            .execute()
            .value
        log.info("Fetched \(rows.count) exercises")
        return rows.map { $0.toExercise() }
    }

    /// Creates a catalog entry with an id chosen here, so an exercise can be
    /// used in a workout before the server has heard of it, and sending it
    /// twice after a lost reply does no harm. If a live row with the same
    /// case-insensitive name already exists (the DB unique index
    /// backstops the picker's client-side check), fetches and returns
    /// that row instead of failing — create is effectively find-or-create.
    func create(
        id: UUID = UUID(), name: String, muscleGroups: [MuscleGroup], userId: UUID
    ) async throws -> Exercise {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = ExerciseRowInsert(
            id: id,
            user_id: userId,
            name: trimmed,
            muscle_groups: muscleGroups.map(\.rawValue)
        )
        do {
            let row: ExerciseRow = try await client
                .from("exercises")
                .insert(payload)
                .select()
                .single()
                .execute()
                .value
            log.info("Created exercise id=\(row.id) name=\(trimmed)")
            return row.toExercise()
        } catch {
            // Unique-violation race (23505): another device created the same
            // name between our check and insert. Resolve to the winner.
            if let existing = try? await fetchByName(trimmed, userId: userId) {
                log.info("Create raced an existing row — using id=\(existing.id)")
                return existing
            }
            throw error
        }
    }

    /// Updates a catalog entry's name + muscle groups.
    func update(id: UUID, name: String, muscleGroups: [MuscleGroup]) async throws {
        struct Patch: Encodable {
            let name: String
            let muscle_groups: [String]
        }
        try await client
            .from("exercises")
            .update(Patch(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                muscle_groups: muscleGroups.map(\.rawValue)
            ))
            .eq("id", value: id)
            .execute()
        log.info("Updated exercise id=\(id)")
    }

    /// Soft delete. Past workout notes keep rendering from their
    /// denormalized entry names; the progression history stays queryable
    /// by id if the user re-creates the exercise later (new id) — a
    /// restore UI can land with Recently Deleted (Phase F+).
    func softDelete(id: UUID) async throws {
        struct Patch: Encodable { let deleted_at: Date }
        try await client
            .from("exercises")
            .update(Patch(deleted_at: .now))
            .eq("id", value: id)
            .execute()
        log.info("Soft-deleted exercise id=\(id)")
    }

    private func fetchByName(_ name: String, userId: UUID) async throws -> Exercise? {
        let canonical = Exercise.canonicalName(name)
        // `%` and `_` are wildcards here.
        let pattern = canonical.replacing(#/[\\%_]/#) { "\\" + $0.output }
        let rows: [ExerciseRow] = try await client
            .from("exercises")
            .select()
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .ilike("name", pattern: pattern)
            .execute()
            .value
        return rows.first { Exercise.canonicalName($0.name) == canonical }?.toExercise()
    }

    // MARK: - workout_sets view reads

    /// Most-recent logged info per exercise, for the picker's "Last: Mar 15
    /// · 225 lb × 5" captions and Progress's exercise list, so it has every
    /// exercise that was ever logged.
    ///
    /// Reads the newest `windowLimit` sets, then the newest sets of the
    /// exercises that weren't among them, until none are left. Most people
    /// need one request.
    func fetchLastLogged(userId: UUID, windowLimit: Int = 400) async throws -> [UUID: ExerciseLastLogged] {
        var result: [UUID: ExerciseLastLogged] = [:]
        while true {
            var query = client
                .from("workout_sets")
                .select()
                .eq("user_id", value: userId)
                .not("occurred_at", operator: .is, value: "null")
                .not("exercise_id", operator: .is, value: "null")
            if !result.isEmpty {
                query = query.not("exercise_id", operator: .in, value: "(\(result.keys.map(\.uuidString).joined(separator: ",")))")
            }
            let rows: [WorkoutSetRow] = try await query
                .order("occurred_at", ascending: false)
                .limit(windowLimit)
                .execute()
                .value
            let found = Self.lastLogged(rows)
            result.merge(found) { first, _ in first }
            if rows.count < windowLimit || found.isEmpty { break }
        }
        log.info("Last-logged info for \(result.count) exercises")
        return result
    }

    private static func lastLogged(_ rows: [WorkoutSetRow]) -> [UUID: ExerciseLastLogged] {
        var result: [UUID: ExerciseLastLogged] = [:]
        for row in rows {
            guard let exerciseId = row.exercise_id, let date = row.occurred_at else { continue }
            // Rows arrive newest-first; keep the heaviest set of the newest
            // day so the caption shows the day's top set, not its last-
            // entered one.
            if let existing = result[exerciseId] {
                let sameDay = Calendar.current.isDate(existing.date, inSameDayAs: date)
                if sameDay, (row.weight_kg ?? 0) > (existing.weightKg ?? 0) {
                    result[exerciseId] = ExerciseLastLogged(
                        date: existing.date,
                        weightKg: row.weight_kg,
                        reps: row.reps
                    )
                }
            } else {
                result[exerciseId] = ExerciseLastLogged(
                    date: date,
                    weightKg: row.weight_kg,
                    reps: row.reps
                )
            }
        }
        return result
    }

    /// Full set history for one exercise, oldest-first — the progression
    /// chart's data source (wireframe Screen 5). One exercise's lifetime
    /// history is small (daily logging for 5 years ≈ low thousands of
    /// rows), and Postgres does the filtering.
    func fetchHistory(exerciseId: UUID, userId: UUID) async throws -> [WorkoutSetSample] {
        // In pages: a response stops at 1,000 rows without saying so, and
        // oldest-first the ones missing would be the newest.
        var rows: [WorkoutSetRow] = []
        while true {
            let page: [WorkoutSetRow] = try await client
                .from("workout_sets")
                .select()
                .eq("user_id", value: userId)
                .eq("exercise_id", value: exerciseId)
                .not("occurred_at", operator: .is, value: "null")
                .order("occurred_at", ascending: true)
                .order("note_id", ascending: true)
                .order("entry_index", ascending: true)
                .order("set_index", ascending: true)
                .range(from: rows.count, to: rows.count + 999)
                .execute()
                .value
            rows += page
            if page.count < 1000 { break }
        }
        return rows.compactMap { $0.toSample() }
    }
}

/// Picker caption payload: when the exercise was last logged and its top
/// set that day.
struct ExerciseLastLogged: Hashable, Codable {
    let date: Date
    let weightKg: Double?
    let reps: Int?
}

/// One flattened set row from the `workout_sets` view, made chart-ready
/// (non-nil date, typed fields).
struct WorkoutSetSample: Hashable, Identifiable {
    var id: String { "\(noteId.uuidString)-\(entryIndex)-\(setIndex)" }
    let noteId: UUID
    let occurredAt: Date
    let entryIndex: Int
    let setIndex: Int
    let reps: Int?
    let weightKg: Double?
    let durationSeconds: Int?
    let distanceMeters: Double?

    /// Epley estimate, mirroring `WorkoutSet.estimatedOneRepMaxKg`.
    var estimatedOneRepMaxKg: Double? {
        guard let weightKg, let reps, reps > 0 else { return nil }
        if reps == 1 { return weightKg }
        return weightKg * (1.0 + Double(reps) / 30.0)
    }
}

// MARK: - Row DTOs

private struct ExerciseRow: Decodable {
    let id: UUID
    let user_id: UUID
    let name: String
    let muscle_groups: [String]
    let created_at: Date
    let deleted_at: Date?

    func toExercise() -> Exercise {
        Exercise(
            id: id,
            name: name,
            muscleGroups: muscle_groups.map { MuscleGroup.from(raw: $0) },
            createdAt: created_at
        )
    }
}

private struct ExerciseRowInsert: Encodable {
    let id: UUID
    let user_id: UUID
    let name: String
    let muscle_groups: [String]
}

private struct WorkoutSetRow: Decodable {
    let note_id: UUID
    let user_id: UUID
    let occurred_at: Date?
    let exercise_id: UUID?
    let exercise_name: String?
    let entry_index: Int
    let set_index: Int
    let reps: Int?
    let weight_kg: Double?
    let duration_s: Int?
    let distance_m: Double?

    func toSample() -> WorkoutSetSample? {
        guard let occurred_at else { return nil }
        return WorkoutSetSample(
            noteId: note_id,
            occurredAt: occurred_at,
            entryIndex: entry_index,
            setIndex: set_index,
            reps: reps,
            weightKg: weight_kg,
            durationSeconds: duration_s,
            distanceMeters: distance_m
        )
    }
}
