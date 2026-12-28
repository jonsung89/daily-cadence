import Foundation

/// One row of the user's personal exercise catalog (`exercises` table).
///
/// The catalog auto-builds from logging (spec: "Structure Emerges, Not
/// Imposed") — creating an entry in the picker INSERTs here, and the
/// progression chart keys off `id` so renames don't orphan history.
struct Exercise: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var muscleGroups: [MuscleGroup]
    let createdAt: Date

    /// The database accepts names up to this long.
    static let maxNameLength = 80

    /// Case-insensitive, whitespace-trimmed canonical form used for
    /// duplicate checks — matches the DB's unique index expression
    /// `(user_id, lower(btrim(name)))`.
    static func canonicalName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Fixed muscle-group vocabulary presented by the picker (wireframe Screen
/// 3a tabs + shoulders/core, which every modern logger includes). The DB
/// column is free-form `text[]` so future custom groups don't need a
/// migration; unknown raw values decode to `.other`.
enum MuscleGroup: String, CaseIterable, Identifiable, Codable {
    case chest
    case back
    case legs
    case shoulders
    case arms
    case core
    case cardio
    case flexibility
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chest:       return "Chest"
        case .back:        return "Back"
        case .legs:        return "Legs"
        case .shoulders:   return "Shoulders"
        case .arms:        return "Arms"
        case .core:        return "Core"
        case .cardio:      return "Cardio"
        case .flexibility: return "Flexibility"
        case .other:       return "Other"
        }
    }

    /// Lenient parse for DB round-trips: unknown strings → `.other` so a
    /// future custom group never crashes an old client.
    static func from(raw: String) -> MuscleGroup {
        MuscleGroup(rawValue: raw.lowercased()) ?? .other
    }
}
