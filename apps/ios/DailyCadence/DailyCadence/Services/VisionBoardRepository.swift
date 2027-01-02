import Foundation
import Supabase

protocol VisionBoardServer {
    func fetchBoards(userId: UUID) async throws -> [VisionBoard]
    func save(_ board: VisionBoard, userId: UUID) async throws
}

/// A change between reading and writing mustn't overwrite another phone's edit.
final class VisionBoardRepository: VisionBoardServer {
    private let makeClient: () -> SupabaseClient
    private lazy var client = makeClient()
    private var versions: [UUID: String] = [:]

    init(client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client) { makeClient = client }

    func fetchBoards(userId: UUID) async throws -> [VisionBoard] {
        var result: [VisionBoard] = []
        var stamps: [UUID: String] = [:]
        while true {
            let rows: [Row] = try await client.from("vision_boards")
                .select("id,challenge_id,state,updated_at,deleted_at").eq("user_id", value: userId)
                .order("id").range(from: result.count, to: result.count + 999).execute().value
            for row in rows {
                var board = row.state
                board.id = row.id
                board.challengeId = row.challenge_id ?? board.challengeId
                board.deletedAt = row.deleted_at
                result.append(board)
                stamps[row.id] = row.updated_at
            }
            if rows.count < 1000 { break }
        }
        versions = stamps
        return result
    }

    func save(_ board: VisionBoard, userId: UUID) async throws {
        let change = Change(id: board.id, user_id: userId, challenge_id: board.challengeId, state: board,
                            updated_at: board.changedAt, deleted_at: board.deletedAt.map { .string($0.ISO8601Format()) } ?? .null)
        let table = client.from("vision_boards")
        let query: PostgrestFilterBuilder
        if let version = versions[board.id] {
            query = try table.update(change).eq("user_id", value: userId).eq("id", value: board.id).eq("updated_at", value: version)
        } else {
            // A concurrent insert leaves the row untouched and returns no stamp.
            query = try table.upsert(change, onConflict: "id", ignoreDuplicates: true)
        }
        let rows: [Stamp] = try await query.select("updated_at").execute().value
        guard let row = rows.first else { throw Conflict() }
        versions[board.id] = row.updated_at
    }

    struct Conflict: Error {}
    private nonisolated struct Stamp: Decodable { let updated_at: String }
    private struct Row: Decodable {
        let id: UUID
        let challenge_id: UUID?
        let state: VisionBoard
        let updated_at: String
        let deleted_at: Date?
    }

    private struct Change: Encodable {
        let id: UUID, user_id: UUID, challenge_id: UUID?
        let state: VisionBoard
        let updated_at: Date
        let deleted_at: AnyJSON
    }
}
