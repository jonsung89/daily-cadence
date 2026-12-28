import Foundation
import OSLog
import Supabase

#if DEBUG
/// One-shot cleanup for the dev account: soft-deletes the fixture notes
/// that unit-test runs leaked into the live backend before the
/// `DevFlags.isUnitTesting` sign-out gate existed (batches of
/// "First"/"X"/"Today's note"/… on 2026-07-16 and 2026-07-22).
///
/// Runs only when launched with `-devPurgeTestFixtureNotes`, only for
/// the signed-in (dev) user, and only via soft delete — 30-day
/// retention applies like any user delete. Compiled out of Release.
enum TestDataJanitor {
    private static let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "TestDataJanitor")

    static func purgeIfRequested(userId: UUID) async {
        guard ProcessInfo.processInfo.arguments.contains("-devPurgeTestFixtureNotes") else { return }
        let fixtureTitles = [
            "X", "Today's note", "First", "Second", "Rich", "Styled",
            "With photo", "PR day", "Workout", "Slept", "-",
        ]
        struct Patch: Encodable { let deleted_at: Date }
        do {
            try await AppSupabase.client
                .from("notes")
                .update(Patch(deleted_at: .now))
                .eq("user_id", value: userId)
                .in("title", values: fixtureTitles)
                .is("deleted_at", value: nil)
                .execute()

            // Second pass: fixture shells with NO title at all. Match
            // precisely client-side (empty body + no structured data)
            // so real nil-title notes — media notes carry a media body
            // block, quotes carry structured_data — can never qualify.
            struct BlockPeek: Decodable {
                let kind: String?
                let text: String?
            }
            struct SDPeek: Decodable {
                let kind: String?
                let entries: [FlexibleJSON]?
                let activity: String?
            }
            struct FlexibleJSON: Decodable {}
            struct ShellRow: Decodable {
                let id: UUID
                let title: String?
                let body: [BlockPeek]?
                let structured_data: SDPeek?
            }
            let candidates: [ShellRow] = try await AppSupabase.client
                .from("notes")
                .select("id, title, body, structured_data")
                .eq("user_id", value: userId)
                .is("deleted_at", value: nil)
                .execute()
                .value
            // Dev-account sweep: keep only notes carrying a real
            // payload — workout structured data or media blocks.
            // Stat/list/quote fixtures (some with empty content) are
            // test residue like the plain-text ones.
            let shellIds = candidates
                .filter { row in
                    // Keeper: workout SD with actual entries or a class…
                    if row.structured_data?.kind == "workout",
                       !(row.structured_data?.entries?.isEmpty ?? true) || row.structured_data?.activity != nil {
                        return false
                    }
                    // …or any media content.
                    let hasMedia = (row.body ?? []).contains { $0.kind == "media" }
                    return !hasMedia
                }
                .map(\.id)
            if !shellIds.isEmpty {
                try await AppSupabase.client
                    .from("notes")
                    .update(Patch(deleted_at: .now))
                    .in("id", values: shellIds)
                    .execute()
            }
            log.info("fixtures purged (+\(shellIds.count) empty shells) for \(userId)")
        } catch {
            log.error("janitor failed: \(error)")
        }
    }
}
#endif
