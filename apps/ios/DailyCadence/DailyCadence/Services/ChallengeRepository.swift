import Foundation
import Supabase

/// Keep the server's exact timestamp. A round trip through Date can lose digits.
struct ChallengeVersion<Value> {
    let state: Value
    let updated_at: String
}

/// A save returns false if another iPhone wrote the row since we read it.
protocol ChallengeServer {
    func challengeRows(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeRow]
    func dayRows(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDayRow]
    func challenges(userId: UUID, range: ClosedRange<Int>) async throws -> [Challenge]
    func days(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDay]
    func days(for id: UUID, userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDay]
    func deleteDays(for id: UUID, userId: UUID) async throws
    func challenge(_ id: UUID, userId: UUID) async throws -> ChallengeVersion<Challenge>?
    func day(_ id: UUID, on day: CalendarDay, userId: UUID) async throws -> ChallengeVersion<ChallengeDay>?
    func save(_ challenge: Challenge, userId: UUID, replacing version: String?) async throws -> Bool
    func save(_ day: ChallengeDay, userId: UUID, replacing version: String?) async throws -> Bool
}

extension ChallengeServer {
    func challengeRows(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeRow] {
        try await challenges(userId: userId, range: range).map { ChallengeRow(id: $0.id, state: $0) }
    }

    func dayRows(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDayRow] {
        try await days(userId: userId, range: range).map { ChallengeDayRow(id: $0.challengeId, state: $0) }
    }
}

final class ChallengeRepository: ChallengeServer {
    static let shared = ChallengeRepository()

    private let makeClient: () -> PostgrestClient
    private lazy var client = makeClient()

    init(client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client) {
        makeClient = { client().schema("public") }
    }

    init(database: PostgrestClient) { makeClient = { database } }

    // Count unreadable rows too, so one bad row can't hide the next page.
    func challengeRows(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeRow] {
        try await client.from("challenges").select("id,state")
            .eq("user_id", value: userId).order("id")
            .range(from: range.lowerBound, to: range.upperBound).execute().value
    }

    func dayRows(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDayRow] {
        try await client.from("challenge_days").select("challenge_id,day,state")
            .eq("user_id", value: userId).order("day").order("challenge_id")
            .range(from: range.lowerBound, to: range.upperBound).execute().value
    }

    func challenges(userId: UUID, range: ClosedRange<Int>) async throws -> [Challenge] {
        try await challengeRows(userId: userId, range: range).compactMap(\.state)
    }

    func days(userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDay] {
        try await dayRows(userId: userId, range: range).compactMap(\.state)
    }

    func days(for id: UUID, userId: UUID, range: ClosedRange<Int>) async throws -> [ChallengeDay] {
        let rows: [ChallengeDayRow] = try await client.from("challenge_days").select("challenge_id,day,state,updated_at")
            .eq("user_id", value: userId).eq("challenge_id", value: id).order("day")
            .range(from: range.lowerBound, to: range.upperBound).execute().value
        // Deleting the whole set is safe only if every photo reference was read.
        return try rows.map { try $0.version().state }
    }

    func deleteDays(for id: UUID, userId: UUID) async throws {
        try await client.from("challenge_days").delete()
            .eq("user_id", value: userId).eq("challenge_id", value: id).execute()
    }

    func challenge(_ id: UUID, userId: UUID) async throws -> ChallengeVersion<Challenge>? {
        let rows: [ChallengeRow] = try await client.from("challenges").select("id,state,updated_at")
            .eq("user_id", value: userId).eq("id", value: id).execute().value
        return try rows.first?.version()
    }

    func day(_ id: UUID, on day: CalendarDay, userId: UUID) async throws -> ChallengeVersion<ChallengeDay>? {
        let rows: [ChallengeDayRow] = try await client.from("challenge_days").select("challenge_id,day,state,updated_at")
            .eq("user_id", value: userId).eq("challenge_id", value: id).eq("day", value: day.string)
            .execute().value
        return try rows.first?.version()
    }

    private struct Written: Decodable { let updated_at: String }

    func save(_ challenge: Challenge, userId: UUID, replacing version: String?) async throws -> Bool {
        struct Row: Encodable {
            let id: UUID
            let user_id: UUID
            let state: Challenge
            let created_at: Date
            let deleted_at: Date?

            func encode(to encoder: Encoder) throws {
                var box = encoder.container(keyedBy: CodingKeys.self)
                try box.encode(id, forKey: .id)
                try box.encode(user_id, forKey: .user_id)
                try box.encode(state, forKey: .state)
                try box.encode(created_at, forKey: .created_at)
                try box.encode(deleted_at, forKey: .deleted_at)
            }

            enum CodingKeys: CodingKey { case id, user_id, state, created_at, deleted_at }
        }
        let row = Row(id: challenge.id, user_id: userId, state: challenge, created_at: challenge.createdAt, deleted_at: challenge.deletedAt)
        let table = client.from("challenges")
        let write: PostgrestFilterBuilder
        if let version {
            write = try table.update(row).eq("user_id", value: userId).eq("id", value: challenge.id)
                .eq("updated_at", value: version)
        } else {
            write = try table.upsert(row, onConflict: "id", ignoreDuplicates: true)
        }
        let result: [Written] = try await write.select("updated_at").execute().value
        return !result.isEmpty
    }

    func save(_ day: ChallengeDay, userId: UUID, replacing version: String?) async throws -> Bool {
        struct Row: Encodable {
            let challenge_id: UUID
            let user_id: UUID
            let day: String
            let state: ChallengeDay
        }
        let row = Row(challenge_id: day.challengeId, user_id: userId, day: day.day.string, state: day)
        let table = client.from("challenge_days")
        let write: PostgrestFilterBuilder
        if let version {
            write = try table.update(row).eq("user_id", value: userId)
                .eq("challenge_id", value: day.challengeId).eq("day", value: day.day.string)
                .eq("updated_at", value: version)
        } else {
            write = try table.upsert(row, onConflict: "challenge_id,day", ignoreDuplicates: true)
        }
        let result: [Written] = try await write.select("updated_at").execute().value
        return !result.isEmpty
    }
}

/// Bulk reads can skip a row. Compare-and-write must never mistake it for an insert.
struct ChallengeRow: Decodable {
    let id: UUID
    let state: Challenge?
    var updated_at: String?

    func version() throws -> ChallengeVersion<Challenge> {
        guard let state, let updated_at else { throw URLError(.cannotParseResponse) }
        return ChallengeVersion(state: state, updated_at: updated_at)
    }
}

extension ChallengeRow {
    private enum Keys: CodingKey { case id, state, updated_at }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        id = try box.decode(UUID.self, forKey: .id)
        updated_at = try box.decodeIfPresent(String.self, forKey: .updated_at)
        let value = try? box.decode(Challenge.self, forKey: .state)
        state = value?.id == id ? value : nil
    }
}

struct ChallengeDayRow: Decodable {
    let id: UUID
    let state: ChallengeDay?
    var updated_at: String?

    func version() throws -> ChallengeVersion<ChallengeDay> {
        guard let state, let updated_at else { throw URLError(.cannotParseResponse) }
        return ChallengeVersion(state: state, updated_at: updated_at)
    }
}

extension ChallengeDayRow {
    private enum Keys: CodingKey { case challenge_id, day, state, updated_at }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        id = try box.decode(UUID.self, forKey: .challenge_id)
        updated_at = try box.decodeIfPresent(String.self, forKey: .updated_at)
        let date = try? box.decode(String.self, forKey: .day)
        let value = try? box.decode(ChallengeDay.self, forKey: .state)
        state = value?.challengeId == id && value?.day.string == date ? value : nil
    }
}

extension Challenge {
    /// Settings travel together. Decisions about missed days can be made separately.
    func joined(with other: Challenge) -> Challenge {
        var latest = changedAt >= other.changedAt ? self : other
        if latest.deletedAt == nil { latest.deletedAt = deletedAt ?? other.deletedAt }
        let list = (tasksChangedAt ?? .distantPast) > (other.tasksChangedAt ?? .distantPast) ? self : other
        latest.tasks = list.tasks
        latest.removedTasks = list.removedTasks
        latest.tasksChangedAt = list.tasksChangedAt
        if earlierTries.count == other.earlierTries.count {
            latest.leftAt = leftAt ?? other.leftAt
            latest.hasSeenEnd = hasSeenEnd || other.hasSeenEnd
            latest.startingPages = startingPages.merging(other.startingPages) { _, remote in remote }
        } else {
            // A later rename on an older copy can't undo a restart.
            let restarted = earlierTries.count > other.earlierTries.count ? self : other
            latest.startsOn = restarted.startsOn
            latest.earlierTries = restarted.earlierTries
            latest.keptGoing = restarted.keptGoing
            latest.leftAt = restarted.leftAt
            latest.hasSeenEnd = restarted.hasSeenEnd
            latest.startingPages = restarted.startingPages
            if list.earlierTries.count < restarted.earlierTries.count, let edit = list.tasksChangedAt {
                // The other phone edited its list since the restart, on the old try.
                latest.dateTasks(from: restarted, on: latest.day(at: edit))
                latest.tasksChangedAt = edit
            }
        }
        if earlierTries.count == other.earlierTries.count, startsOn == other.startsOn {
            latest.keptGoing = keptGoing.union(other.keptGoing)
            for past in earlierTries + other.earlierTries {
                if let index = latest.earlierTries.firstIndex(where: { $0.start == past.start && $0.end == past.end }) {
                    if latest.earlierTries[index].tasks == nil { latest.earlierTries[index].tasks = past.tasks }
                } else {
                    latest.earlierTries.append(past)
                }
            }
            latest.earlierTries.sort { $0.start < $1.start }
        }
        return latest
    }
}

extension ChallengeRepository {
    /// An upload may have succeeded just before the connection dropped.
    /// The filename belongs to this one photo and never gets reused.
    static func upload(_ data: Data, type: String, name: String, userId: UUID, media: any MediaStorage) async throws -> MediaRef {
        do {
            return try await media.upload(data, contentType: type, userId: userId, filename: name)
        } catch let error as StorageError where error.error == "Duplicate" || error.statusCode == "409" {
            return MediaRef(provider: media.providerId, path: "\(userId.uuidString.lowercased())/\(name)")
        }
    }
}
