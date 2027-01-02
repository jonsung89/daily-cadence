import Foundation
import OSLog

/// Brings Apple Health workout sessions (Watch, WHOOP, Oura, anything that
/// lands as an HKWorkout) into the journal.
///
/// Rules:
/// - A session the user also logged as a workout is added to that note:
///   heart rate, calories, distance. `HealthMatcher` decides which.
/// - Any other session gets one Activity note, stamped at its start and
///   tagged `apple-health`.
/// - Sessions are recognized by the HK uuid in `structured_data.hk_uuid`.
///   Deleted notes count too: removing a card means it never comes back.
/// - Runs after every Health refresh (app opening, a workout being saved,
///   Progress). Does nothing when nothing is new.
enum HealthAutoImporter {
    private static let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "HealthAutoImporter")

    /// Refreshes can stack up; only one pass runs at a time.
    @MainActor private static var isRunning = false

    /// The journal note for a session nobody wrote down.
    static func note(for session: HealthSession) -> MockNote {
        MockNote(
            occurredAt: session.start,
            type: .activity,
            content: .text(title: session.activityName),
            tags: [HealthMatcher.importTag],
            healthImportUUID: session.id,
            details: NoteDetails(health: session.summary)
        )
    }

    @MainActor
    static func sync(userId: UUID, workouts: [HealthWorkout]) async {
        let sessions = HealthMatcher.sessions(from: workouts)
        guard let first = sessions.map(\.start).min(), let last = sessions.map(\.end).max(), !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        let repository = NotesRepository.shared, timeline = TimelineStore.shared
        do {
            let known = try await repository.fetchImportedHealthUUIDs(userId: userId)
            let fetchedAt = Date.now
            // A workout can start a while before its session, or be written
            // down after it.
            let fetched = try await repository.fetchNotes(
                userId: userId, from: first.addingTimeInterval(-86_400), to: last.addingTimeInterval(86_400)
            )
            guard AuthStore.shared.currentUserId == userId else { return }
            let notes = timeline.withLocalChanges(fetched, fetchedAt: fetchedAt)
            let plan = HealthMatcher.plan(sessions: sessions, notes: notes, knownIds: known)

            var inserted = 0
            for session in plan.imports {
                do {
                    let card = note(for: session)
                    try await repository.insert(card, userId: userId)
                    guard AuthStore.shared.currentUserId == userId else { return }
                    GoalStore.shared.noteSaved(card)
                    ChallengeStore.shared.noteSaved(card)
                    inserted += 1
                } catch {
                    log.error("Import failed for \(session.activityName): \(error.localizedDescription)")
                }
            }
            for link in plan.links {
                var note = link.note
                if note.unreadColumns.contains(.background) {
                    // Saved without its photo, the card would lose it until
                    // the next fetch.
                    guard let whole = try await repository.fetchNote(id: note.id) else { continue }
                    note = whole
                }
                guard AuthStore.shared.currentUserId == userId else { return }
                timeline.update(HealthMatcher.linked(note, to: link.session), replacing: note)
            }
            for card in plan.redundant { timeline.removeImport(card) }

            guard AuthStore.shared.currentUserId == userId else { return }
            if inserted + plan.links.count + plan.redundant.count > 0 {
                log.info("Health: \(inserted) new, \(plan.links.count) matched, \(plan.redundant.count) merged")
            }
            if inserted > 0 { await timeline.reload(userId: userId) }
        } catch {
            log.error("Health sync failed: \(error.localizedDescription)")
        }
    }

    /// After the user picks a session in the editor: its own card, if there
    /// was one, isn't needed any more.
    @MainActor
    static func removeCards(replacedBy note: MockNote) {
        guard let id = note.healthImportUUID, let date = note.occurredAt else { return }
        let timeline = TimelineStore.shared
        for card in timeline.notes(for: date) where card.id != note.id
            && card.healthImportUUID == id && HealthMatcher.isUntouchedImport(card) {
            timeline.removeImport(card)
        }
    }
}
