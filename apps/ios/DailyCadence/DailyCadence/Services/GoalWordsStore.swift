import Foundation
import Observation
import OSLog
import Supabase

/// The wording in use: the app's own, with what the server changed.
@Observable
@MainActor
final class GoalWordsStore {
    static let shared = GoalWordsStore()

    private(set) var words: GoalWords

    private static let savedKey = "goalWords.saved", askedKey = "goalWords.askedAt"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: () async throws -> GoalWords?
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "GoalWordsStore")

    init(defaults: UserDefaults = .standard, fetch: (() async throws -> GoalWords?)? = nil) {
        self.defaults = defaults
        self.fetch = fetch ?? Self.fetchWords
        let saved = defaults.data(forKey: Self.savedKey).flatMap { try? JSONDecoder().decode(GoalWords.self, from: $0) }
        words = saved.map { GoalWords.bundled.replacing(with: $0) } ?? .bundled
    }

    private static func fetchWords() async throws -> GoalWords? {
        struct Row: Decodable { let value: GoalWords }
        let rows: [Row] = try await AppSupabase.client.from("app_words").select("value").eq("key", value: "goal-lines").limit(1).execute().value
        return rows.first?.value
    }

    /// Asks the server at most once a day. Without it, or without the table,
    /// the app keeps what it has.
    func refresh(now: Date = .now) async {
        if let asked = defaults.object(forKey: Self.askedKey) as? Date, now.timeIntervalSince(asked) < 24 * 60 * 60, asked <= now { return }
        do {
            let changed = try await fetch()
            defaults.set(now, forKey: Self.askedKey)
            // Taken off the server again: back to the app's own.
            defaults.set(try changed.map { try JSONEncoder().encode($0) }, forKey: Self.savedKey)
            let latest = changed.map { GoalWords.bundled.replacing(with: $0) } ?? .bundled
            if words != latest { words = latest }
        } catch {
            log.info("No new wording: \(error.localizedDescription)")
        }
    }
}
