import Foundation
import Supabase

/// What `GoalStore` needs from the server.
protocol GoalServer {
    func save(_ goal: Goal, userId: UUID) async throws
    func save(_ completion: GoalCompletion, userId: UUID) async throws
    func remove(_ goalId: UUID, day: CalendarDay, userId: UUID) async throws
    func fetchGoals(userId: UUID) async throws -> [Goal]
    /// Days done from `start` up to, but not including, `end`.
    func fetchCompletions(userId: UUID, from start: CalendarDay, to end: CalendarDay?) async throws -> [GoalCompletion]
    /// How many days each goal was done, per month.
    func fetchMonths(userId: UUID) async throws -> [GoalMonth]
}

struct GoalMonth: Hashable, Codable {
    let goalId: UUID
    /// The first of the month.
    let month: CalendarDay
    var daysDone: Int
}

/// The `goals` and `goal_completions` tables.
final class GoalRepository: GoalServer {
    static let shared = GoalRepository()

    /// The server returns at most this many rows for one request.
    private static let pageSize = 1000

    private let makeClient: () -> SupabaseClient
    private lazy var client = makeClient()

    init(client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client) {
        makeClient = client
    }

    func save(_ goal: Goal, userId: UUID) async throws {
        try await client.from("goals").upsert(GoalRow(goal, userId: userId), onConflict: "id").execute()
    }

    func save(_ completion: GoalCompletion, userId: UUID) async throws {
        try await client.from("goal_completions")
            .upsert(CompletionRow(completion, userId: userId), onConflict: "goal_id,day")
            .execute()
    }

    func remove(_ goalId: UUID, day: CalendarDay, userId: UUID) async throws {
        try await client.from("goal_completions").delete()
            .eq("user_id", value: userId)
            .eq("goal_id", value: goalId)
            .eq("day", value: day.string)
            .execute()
    }

    func fetchGoals(userId: UUID) async throws -> [Goal] {
        let rows: [GoalRow] = try await client.from("goals").select()
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .order("created_at", ascending: true)
            .execute().value
        return rows.map(\.goal)
    }

    func fetchCompletions(userId: UUID, from start: CalendarDay, to end: CalendarDay?) async throws -> [GoalCompletion] {
        var result: [GoalCompletion] = []
        while true {
            var query = client.from("goal_completions").select()
                .eq("user_id", value: userId)
                .gte("day", value: start.string)
            if let end { query = query.lt("day", value: end.string) }
            let rows: [CompletionRow] = try await query
                .order("day").order("goal_id")
                .range(from: result.count, to: result.count + Self.pageSize - 1)
                .execute().value
            result += rows.compactMap(\.completion)
            // A row that couldn't be read would throw off the next offset.
            guard rows.count == Self.pageSize, rows.allSatisfy({ $0.completion != nil }) else { return result }
        }
    }

    func fetchMonths(userId: UUID) async throws -> [GoalMonth] {
        var result: [GoalMonth] = []
        while true {
            let rows: [MonthRow] = try await client.from("goal_months").select()
                .eq("user_id", value: userId)
                .order("month").order("goal_id")
                .range(from: result.count, to: result.count + Self.pageSize - 1)
                .execute().value
            result += rows.compactMap(\.month_)
            guard rows.count == Self.pageSize, rows.allSatisfy({ $0.month_ != nil }) else { return result }
        }
    }
}

// MARK: - Wire types

private struct GoalRow: Codable {
    var id: UUID
    var user_id: UUID
    var preset: String?
    var name: String
    var symbol: String
    var color: String
    var times_per_week: Int
    var weekdays: [Int]
    var counts: [String]
    var reminder_minutes: Int?
    var plan: GoalPlan?
    var starts_on: String?
    var created_at: Date
    var paused_at: Date?
    var deleted_at: Date?

    init(_ goal: Goal, userId: UUID) {
        id = goal.id
        user_id = userId
        preset = goal.preset
        name = goal.name
        symbol = goal.symbol
        color = goal.color.rawValue
        times_per_week = goal.timesPerWeek
        weekdays = goal.weekdays.sorted()
        counts = goal.counts.map(\.rawValue).sorted()
        reminder_minutes = goal.reminderMinutes
        plan = goal.plan
        starts_on = goal.startsOn?.string
        created_at = goal.createdAt
        paused_at = goal.pausedAt
        deleted_at = goal.deletedAt
    }

    /// Writes empty values too. Left out, turning a reminder off or resuming
    /// a goal would keep the old value on the server.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(user_id, forKey: .user_id)
        try c.encode(preset, forKey: .preset)
        try c.encode(name, forKey: .name)
        try c.encode(symbol, forKey: .symbol)
        try c.encode(color, forKey: .color)
        try c.encode(times_per_week, forKey: .times_per_week)
        try c.encode(weekdays, forKey: .weekdays)
        try c.encode(counts, forKey: .counts)
        try c.encode(reminder_minutes, forKey: .reminder_minutes)
        try c.encode(plan, forKey: .plan)
        try c.encode(starts_on, forKey: .starts_on)
        try c.encode(created_at, forKey: .created_at)
        try c.encode(paused_at, forKey: .paused_at)
        try c.encode(deleted_at, forKey: .deleted_at)
    }

    var goal: Goal {
        Goal(
            id: id, preset: preset, name: name, symbol: symbol, color: GoalColor(rawValue: color) ?? .sage,
            timesPerWeek: times_per_week, weekdays: Set(weekdays),
            counts: Set(counts.compactMap(GoalSource.init(rawValue:))), reminderMinutes: reminder_minutes, plan: plan,
            startsOn: starts_on.flatMap { CalendarDay($0) }, createdAt: created_at, pausedAt: paused_at, deletedAt: deleted_at
        )
    }
}

private struct CompletionRow: Codable {
    var goal_id: UUID
    var user_id: UUID
    var day: String
    var note_id: UUID?
    var by_hand: Bool

    init(_ completion: GoalCompletion, userId: UUID) {
        goal_id = completion.goalId
        user_id = userId
        day = completion.day.string
        note_id = completion.noteId
        by_hand = completion.byHand
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(goal_id, forKey: .goal_id)
        try c.encode(user_id, forKey: .user_id)
        try c.encode(day, forKey: .day)
        try c.encode(note_id, forKey: .note_id)
        try c.encode(by_hand, forKey: .by_hand)
    }

    var completion: GoalCompletion? {
        CalendarDay(day).map { GoalCompletion(goalId: goal_id, day: $0, noteId: note_id, byHand: by_hand) }
    }
}

private struct MonthRow: Decodable {
    var goal_id: UUID
    var month: String
    var days_done: Int

    var month_: GoalMonth? {
        CalendarDay(month).map { GoalMonth(goalId: goal_id, month: $0, daysDone: days_done) }
    }
}
