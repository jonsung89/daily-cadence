import Foundation
import Testing
@testable import DailyCadence

/// Coverage for the workout data model: set math (volume, Epley 1RM),
/// entry aggregates, the snake_case JSON contract that the `workout_sets`
/// SQL view flattens, and lb↔kg conversion stability.
struct WorkoutTests {

    // MARK: - Set math

    @Test func volumeSumsRepsTimesWeight() {
        let entry = WorkoutEntry(name: "Squat", sets: [
            WorkoutSet(reps: 5, weightKg: 100),
            WorkoutSet(reps: 5, weightKg: 100),
            WorkoutSet(reps: 3, weightKg: 110),
        ])
        let expected: Double = 500 + 500 + 330
        #expect(entry.volumeKg == expected)
    }

    @Test func volumeIgnoresIncompleteSets() {
        let entry = WorkoutEntry(name: "Squat", sets: [
            WorkoutSet(reps: 5, weightKg: 100),
            WorkoutSet(reps: 5),                      // bodyweight — no load
            WorkoutSet(weightKg: 60),                 // no reps typed yet
            WorkoutSet(durationSeconds: 600),         // cardio-shaped
        ])
        #expect(entry.volumeKg == 500)
    }

    @Test func epleyEstimate() throws {
        // 100 kg × 5 reps → 100 × (1 + 5/30) ≈ 116.67
        let set = WorkoutSet(reps: 5, weightKg: 100)
        let est = try #require(set.estimatedOneRepMaxKg)
        #expect(abs(est - 116.666) < 0.01)
    }

    @Test func epleySingleRepIsExactWeight() {
        #expect(WorkoutSet(reps: 1, weightKg: 140).estimatedOneRepMaxKg == 140)
    }

    @Test func epleyNeedsBothFields() {
        #expect(WorkoutSet(reps: 5).estimatedOneRepMaxKg == nil)
        #expect(WorkoutSet(weightKg: 100).estimatedOneRepMaxKg == nil)
        #expect(WorkoutSet(reps: 0, weightKg: 100).estimatedOneRepMaxKg == nil)
    }

    @Test func topSetPicksHeaviest() {
        let entry = WorkoutEntry(name: "Bench", sets: [
            WorkoutSet(reps: 8, weightKg: 80),
            WorkoutSet(reps: 3, weightKg: 95),
            WorkoutSet(reps: 10),
        ])
        #expect(entry.topSet?.weightKg == 95)
    }

    @Test func cardioAggregates() {
        let entry = WorkoutEntry(name: "Run", sets: [
            WorkoutSet(durationSeconds: 1200, distanceMeters: 3000),
            WorkoutSet(durationSeconds: 600, distanceMeters: 1500),
        ])
        #expect(entry.totalDurationSeconds == 1800)
        #expect(entry.totalDistanceMeters == 4500)
        #expect(entry.looksLikeCardio)
    }

    @Test func strengthEntryIsNotCardio() {
        let entry = WorkoutEntry(name: "Squat", sets: [WorkoutSet(reps: 5, weightKg: 100)])
        #expect(!entry.looksLikeCardio)
    }

    @Test func emptySetDetection() {
        #expect(WorkoutSet().isEmpty)
        #expect(!WorkoutSet(reps: 1).isEmpty)
        #expect(!WorkoutSet(durationSeconds: 60).isEmpty)
    }

    // MARK: - Workout-level aggregation

    @Test func totalVolumeAcrossEntries() {
        let entries = [
            WorkoutEntry(name: "A", sets: [WorkoutSet(reps: 10, weightKg: 50)]),
            WorkoutEntry(name: "B", sets: [WorkoutSet(reps: 10, weightKg: 30)]),
        ]
        #expect(entries.totalVolumeKg == 800)
    }

    @Test func totalSetCountSkipsEmptyDraftRows() {
        let entries = [
            WorkoutEntry(name: "A", sets: [WorkoutSet(reps: 5, weightKg: 100), WorkoutSet()]),
        ]
        #expect(entries.totalSetCount == 1)
    }

    @Test func summaryLineCountsOnly() {
        // Volume deliberately absent from the card aggregate (kept in
        // `totalVolumeKg` for stats surfaces).
        let one = [WorkoutEntry(name: "A", sets: [WorkoutSet(reps: 10, weightKg: 45.359237)])]
        #expect(one.summaryLine == "1 exercise · 1 set")

        let several = [
            WorkoutEntry(name: "A", sets: [WorkoutSet(reps: 5, weightKg: 100), WorkoutSet(reps: 5, weightKg: 100)]),
            WorkoutEntry(name: "Run", sets: [WorkoutSet(durationSeconds: 1800)]),
        ]
        #expect(several.summaryLine == "2 exercises · 3 sets")
    }

    // MARK: - JSON contract (what the workout_sets SQL view reads)

    @Test func entryEncodesSnakeCaseKeys() throws {
        let exerciseId = UUID()
        let entry = WorkoutEntry(
            exerciseId: exerciseId,
            name: "Back Squat",
            note: "felt strong",
            sets: [WorkoutSet(reps: 5, weightKg: 102.5)]
        )
        let data = try JSONEncoder().encode(entry)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(Set(object.keys) == ["id", "exercise_id", "name", "note", "sets"])
        #expect(object["exercise_id"] as? String == exerciseId.uuidString)

        let sets = try #require(object["sets"] as? [[String: Any]])
        let set = try #require(sets.first)
        #expect(Set(set.keys) == ["id", "reps", "weight_kg"])
        #expect(set["reps"] as? Int == 5)
        #expect(set["weight_kg"] as? Double == 102.5)
    }

    @Test func cardioSetEncodesDurationAndDistanceKeys() throws {
        let set = WorkoutSet(durationSeconds: 1800, distanceMeters: 5000)
        let data = try JSONEncoder().encode(set)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["id", "duration_s", "distance_m"])
    }

    @Test func entryRoundTrips() throws {
        let original = WorkoutEntry(
            exerciseId: UUID(),
            name: "Bench",
            note: nil,
            sets: [
                WorkoutSet(reps: 8, weightKg: 84),
                WorkoutSet(durationSeconds: 60),
            ]
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(WorkoutEntry.self, from: data)
        #expect(decoded == original)
    }

    @Test func decodeToleratesMissingIds() throws {
        // Hand-written / admin-panel rows may omit ids — decode fills
        // fresh UUIDs instead of throwing (the whole day's fetch would
        // fail otherwise).
        let json = """
        {"name": "Squat", "sets": [{"reps": 5, "weight_kg": 100}]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(WorkoutEntry.self, from: json)
        #expect(decoded.name == "Squat")
        #expect(decoded.sets.count == 1)
        #expect(decoded.sets[0].reps == 5)
    }

    // MARK: - WeightUnit

    @Test func poundsRoundTripIsStable() {
        // 225 lb → kg → display must come back as exactly "225".
        let kg = WeightUnit.pounds.kgValue(fromDisplay: 225)
        #expect(WeightUnit.pounds.formatted(fromKg: kg) == "225")
    }

    @Test func kilogramsKeepHalfSteps() {
        #expect(WeightUnit.kilograms.formatted(fromKg: 102.5) == "102.5")
        #expect(WeightUnit.kilograms.formatted(fromKg: 100) == "100")
    }

    @Test func formattedWithUnitSuffix() {
        #expect(WeightUnit.pounds.formattedWithUnit(fromKg: 45.359237) == "100 lb")
    }

    // MARK: - Session duration

    @Test func durationFormatting() {
        #expect(WorkoutDuration.formatted(seconds: 45 * 60) == "45m")
        #expect(WorkoutDuration.formatted(seconds: 3600) == "1h")
        #expect(WorkoutDuration.formatted(seconds: 68 * 60) == "1h 08m")
        #expect(WorkoutDuration.formatted(seconds: 2 * 3600 + 30 * 60) == "2h 30m")
    }

    // MARK: - Number field parsing

    @Test func numberFieldParsing() {
        #expect(WorkoutNumberField.parse("102.5") == 102.5)
        #expect(WorkoutNumberField.parse("102,5") == 102.5)   // comma locales
        #expect(WorkoutNumberField.parse(" 8 ") == 8)
        #expect(WorkoutNumberField.parse("") == nil)
        #expect(WorkoutNumberField.parse("abc") == nil)
    }
}
