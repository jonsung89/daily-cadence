import Foundation
import Supabase

/// What `IslandStore` needs from the server.
protocol IslandServer {
    func save(_ island: Island, userId: UUID) async throws
    func fetchIslands(userId: UUID) async throws -> [Island]
}

/// The `islands` table.
final class IslandRepository: IslandServer {
    static let shared = IslandRepository()

    private let makeClient: () -> SupabaseClient
    private lazy var client = makeClient()

    init(client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client) {
        makeClient = client
    }

    func save(_ island: Island, userId: UUID) async throws {
        try await client.from("islands")
            .upsert(IslandRow(user_id: userId, year: island.year, state: island), onConflict: "user_id,year")
            .execute()
    }

    func fetchIslands(userId: UUID) async throws -> [Island] {
        let rows: [IslandRow] = try await client.from("islands").select("user_id,year,state")
            .eq("user_id", value: userId)
            .order("year")
            .execute().value
        return rows.map(\.state)
    }
}

private struct IslandRow: Codable {
    var user_id: UUID
    var year: Int
    var state: Island
}
