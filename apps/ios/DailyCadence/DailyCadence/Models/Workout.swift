import Foundation

/// Structured exercise logging inside a workout note (Beyond-MVP block,
/// wireframe Screens 3a/3b/5).
///
/// A workout note is a normal `.text` note whose `structured_data` carries
/// `{"kind": "workout", "entries": [...]}` — same "it's still a note"
/// architecture as Reminders v1. `WorkoutEntry` mirrors one element of that
/// `entries` array; `WorkoutSet` mirrors one element of an entry's `sets`.
///
/// **Units.** Weight is stored canonically in **kilograms** (HealthKit
/// convention) and converted for display per the user's `WeightUnit`
/// preference. Distance is stored in meters, duration in seconds.
///
/// JSON keys are snake_case, matching the schema documented in migration
/// `20260722000001_exercise_tracking.sql` and the `workout_sets` SQL view
/// that flattens them for progression-chart queries.
struct WorkoutEntry: Identifiable, Hashable, Codable {
    /// Client identity for SwiftUI lists + stable reordering. Persisted so
    /// edit sessions keep row identity across round-trips.
    var id: UUID
    /// Link to the user's `exercises` catalog row. Soft reference — the
    /// catalog row may be deleted later; `name` keeps the entry renderable.
    var exerciseId: UUID?
    /// Denormalized display name ("Back Squat"). Source of truth for
    /// rendering; the catalog row's name is only used for picker search
    /// and progression-chart identity.
    var name: String
    /// Optional per-exercise note ("felt strong", "left knee tight").
    var note: String?
    var sets: [WorkoutSet]

    init(
        id: UUID = UUID(),
        exerciseId: UUID? = nil,
        name: String,
        note: String? = nil,
        sets: [WorkoutSet] = []
    ) {
        self.id = id
        self.exerciseId = exerciseId
        self.name = name
        self.note = note
        self.sets = sets
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case exerciseId = "exercise_id"
        case name
        case note
        case sets
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Missing/invalid id (hand-written rows, future admin panel) gets a
        // fresh UUID — harmless because the full entries array re-encodes on
        // every save.
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.exerciseId = try c.decodeIfPresent(UUID.self, forKey: .exerciseId)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.sets = try c.decodeIfPresent([WorkoutSet].self, forKey: .sets) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(exerciseId, forKey: .exerciseId)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encode(sets, forKey: .sets)
    }

    // MARK: - Derived stats

    /// Total lifted volume in kg (Σ reps × weight over strength sets).
    /// Sets missing either reps or weight contribute nothing.
    var volumeKg: Double {
        sets.reduce(0) { total, set in
            guard let reps = set.reps, let kg = set.weightKg else { return total }
            return total + Double(reps) * kg
        }
    }

    /// The heaviest set by weight, if any set carries a weight.
    var topSet: WorkoutSet? {
        sets.filter { $0.weightKg != nil }
            .max { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) }
    }

    /// Best estimated one-rep max across sets (Epley), nil when no set has
    /// both weight and reps.
    var bestEstimatedOneRepMaxKg: Double? {
        let estimates = sets.compactMap { $0.estimatedOneRepMaxKg }
        return estimates.max()
    }

    /// Total cardio duration across sets, in seconds.
    var totalDurationSeconds: Int {
        sets.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
    }

    /// Total cardio distance across sets, in meters.
    var totalDistanceMeters: Double {
        sets.reduce(0) { $0 + ($1.distanceMeters ?? 0) }
    }

    /// True when any set carries cardio fields — drives which input columns
    /// the sets editor shows for this entry.
    var looksLikeCardio: Bool {
        sets.contains { $0.durationSeconds != nil || $0.distanceMeters != nil }
    }
}

/// One logged set. Either strength-shaped (`reps` / `weightKg`), cardio-
/// shaped (`durationSeconds` / `distanceMeters`), or bodyweight (`reps`
/// only). All fields optional so partial rows never block saving.
struct WorkoutSet: Identifiable, Hashable, Codable {
    var id: UUID
    var reps: Int?
    /// Canonical kilograms. Use `WeightUnit` for display conversion.
    var weightKg: Double?
    var durationSeconds: Int?
    var distanceMeters: Double?

    init(
        id: UUID = UUID(),
        reps: Int? = nil,
        weightKg: Double? = nil,
        durationSeconds: Int? = nil,
        distanceMeters: Double? = nil
    ) {
        self.id = id
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case reps
        case weightKg = "weight_kg"
        case durationSeconds = "duration_s"
        case distanceMeters = "distance_m"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.reps = try c.decodeIfPresent(Int.self, forKey: .reps)
        self.weightKg = try c.decodeIfPresent(Double.self, forKey: .weightKg)
        self.durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds)
        self.distanceMeters = try c.decodeIfPresent(Double.self, forKey: .distanceMeters)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(reps, forKey: .reps)
        try c.encodeIfPresent(weightKg, forKey: .weightKg)
        try c.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
        try c.encodeIfPresent(distanceMeters, forKey: .distanceMeters)
    }

    /// True when every field is nil — the sets editor's save path drops
    /// these so phantom rows don't persist.
    var isEmpty: Bool {
        reps == nil && weightKg == nil && durationSeconds == nil && distanceMeters == nil
    }

    /// Epley estimated 1RM: `w × (1 + reps/30)`. Standard formula used by
    /// Strong/Hevy for progression trend lines. Requires both weight and
    /// reps; a 1-rep set estimates as exactly its weight.
    var estimatedOneRepMaxKg: Double? {
        guard let weightKg, let reps, reps > 0 else { return nil }
        if reps == 1 { return weightKg }
        return weightKg * (1.0 + Double(reps) / 30.0)
    }
}

// MARK: - Session duration

enum WorkoutDuration {
    /// "1h 05m" / "45m" — card + editor display for a session length.
    static func formatted(seconds: Int) -> String {
        let totalMinutes = seconds / 60
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 { return "\(m)m" }
        if m == 0 { return "\(h)h" }
        return String(format: "%dh %02dm", h, m)
    }

    /// Lengths to pick from when setting a workout's time.
    static let presetsMinutes: [Int] = [30, 45, 60, 75, 90, 105, 120]
}

// MARK: - Weight unit preference

/// Display unit for weights. Storage is always kg — this only affects
/// formatting and input parsing.
enum WeightUnit: String, CaseIterable, Identifiable {
    case pounds = "lb"
    case kilograms = "kg"

    var id: String { rawValue }

    /// Locale default: US/Liberia/Myanmar → lb, everyone else → kg.
    static var localeDefault: WeightUnit {
        Locale.current.measurementSystem == .us ? .pounds : .kilograms
    }

    static let kgPerPound = 0.45359237

    /// The smallest usual change on a barbell: the lightest plate on each side.
    var step: Double { self == .pounds ? 5 : 2.5 }

    /// kg → display value in this unit.
    func displayValue(fromKg kg: Double) -> Double {
        switch self {
        case .kilograms: return kg
        case .pounds:    return kg / Self.kgPerPound
        }
    }

    /// User-typed value in this unit → canonical kg.
    func kgValue(fromDisplay value: Double) -> Double {
        switch self {
        case .kilograms: return value
        case .pounds:    return value * Self.kgPerPound
        }
    }

    /// Formats a canonical-kg weight for display in this unit, without the
    /// unit suffix. Whole numbers drop the decimal ("225"); fractional
    /// values keep one place ("102.5"). Display rounds to 0.1 which keeps
    /// lb↔kg round-trips stable (225 lb → 102.058 kg → "225").
    func formatted(fromKg kg: Double) -> String {
        let value = (displayValue(fromKg: kg) * 10).rounded() / 10
        if value == value.rounded() {
            return String(Int(value.rounded()))
        }
        return String(format: "%.1f", value)
    }

    /// "225 lb" / "102.5 kg".
    func formattedWithUnit(fromKg kg: Double) -> String {
        "\(formatted(fromKg: kg)) \(rawValue)"
    }
}

// MARK: - Workout-level aggregation

extension Array where Element == WorkoutEntry {
    /// Total lifted volume across all entries, in kg.
    var totalVolumeKg: Double {
        reduce(0) { $0 + $1.volumeKg }
    }

    /// Total set count across entries (empty sets excluded — they never
    /// persist anyway, but drafts can hold them mid-edit).
    var totalSetCount: Int {
        reduce(0) { $0 + $1.sets.filter { !$0.isEmpty }.count }
    }

    /// One-line summary for card rendering: "3 exercises · 24 sets".
    /// Total volume was dropped from the card line (Jon, 2026-07-22) —
    /// session poundage is a stats-surface metric, not journal-card
    /// info; the per-exercise rows already carry the numbers people
    /// track. `totalVolumeKg` stays available for chart surfaces.
    var summaryLine: String {
        var parts: [String] = []
        let exerciseCount = count
        parts.append(exerciseCount == 1 ? "1 exercise" : "\(exerciseCount) exercises")
        let sets = totalSetCount
        if sets > 0 {
            parts.append(sets == 1 ? "1 set" : "\(sets) sets")
        }
        return parts.joined(separator: " · ")
    }
}
