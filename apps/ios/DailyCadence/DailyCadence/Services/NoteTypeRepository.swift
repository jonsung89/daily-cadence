import Foundation
import OSLog
import Supabase

/// The user's own rows in `note_types`.
final class NoteTypeRepository {
    static let shared = NoteTypeRepository()

    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "NoteTypeRepository")
    /// Injectable for tests. A closure, so creating this doesn't touch config.
    private let makeClient: () -> SupabaseClient
    private lazy var client = makeClient()
    private var generalId: UUID?

    init(client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client) {
        makeClient = client
    }

    private struct IdRow: Decodable { let id: UUID }

    private struct Row: Decodable {
        let id: UUID
        let display_name: String
        let color_hex: String
        let icon: String
        let created_at: Date
    }

    private struct Look: Encodable {
        let display_name: String
        let color_hex: String
        let icon: String

        init(_ type: CustomNoteType) {
            display_name = type.name
            color_hex = type.colorHex
            icon = type.icon
        }
    }

    private struct NewRow: Encodable {
        let id: UUID
        let created_by_user_id: UUID
        let slug: String
        let display_name: String
        let color_hex: String
        let icon: String
        let created_at: Date
    }

    /// Oldest first, the order they're shown in.
    func fetchAll(userId: UUID) async throws -> [CustomNoteType] {
        let rows: [Row] = try await client
            .from("note_types")
            .select("id, display_name, color_hex, icon, created_at")
            .eq("created_by_user_id", value: userId)
            .order("created_at").order("id")
            .execute()
            .value
        return rows.map {
            CustomNoteType(id: $0.id, name: $0.display_name, icon: $0.icon, colorHex: $0.color_hex, createdAt: $0.created_at)
        }
    }

    /// Sending the same type twice, after a lost reply, does no harm.
    func create(_ type: CustomNoteType, userId: UUID) async throws {
        let row = NewRow(
            id: type.id, created_by_user_id: userId, slug: "custom-\(type.id.uuidString.lowercased())",
            display_name: type.name, color_hex: type.colorHex, icon: type.icon, created_at: type.createdAt
        )
        do {
            try await client.from("note_types").insert(row, returning: .minimal).execute()
        } catch let error as PostgrestError where error.code == "23505" {
            try await update(type)
        }
    }

    func update(_ type: CustomNoteType) async throws {
        try await client.from("note_types").update(Look(type), returning: .minimal).eq("id", value: type.id).execute()
    }

    /// Moves every note of a type to another one, also the ones in Recently
    /// Deleted, and then deletes the type. The database refuses to delete a
    /// type a note still has.
    func remove(_ id: UUID, movingNotesTo target: NoteType) async throws {
        do {
            try await moveAndDelete(id, target)
        } catch let error as PostgrestError where error.code == PostgrestError.foreignKeyCode {
            // A note with this type was saved between the two steps.
            try await moveAndDelete(id, target)
        }
        log.info("Removed note type \(id)")
    }

    private func moveAndDelete(_ id: UUID, _ target: NoteType) async throws {
        let targetId: UUID = if case .custom(let id) = target { id } else { try await fetchGeneralId() }
        // `minimal`, or the reply would carry every note that moved.
        try await client.from("notes").update(["type_id": targetId], returning: .minimal).eq("type_id", value: id).execute()
        try await client.from("note_types").delete(returning: .minimal).eq("id", value: id).execute()
    }

    private func fetchGeneralId() async throws -> UUID {
        if let generalId { return generalId }
        let row: IdRow = try await client
            .from("note_types")
            .select("id")
            .is("created_by_user_id", value: nil)
            .eq("slug", value: NoteType.general.rawValue)
            .single()
            .execute()
            .value
        generalId = row.id
        return row.id
    }
}

extension PostgrestError {
    /// Postgres `foreign_key_violation`.
    static let foreignKeyCode = "23503"
}
