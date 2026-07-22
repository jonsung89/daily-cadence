import Foundation
import OSLog

/// Auto-creates journal cards from Apple Health workout sessions
/// (Watch-recorded or auto-detected walks/runs, WHOOP/Oura sessions —
/// anything that lands as an HKWorkout).
///
/// Rules:
/// - One Activity note per HK session, stamped at the session's start,
///   metrics in the body ("27 min · 1.5 mi · 120 kcal · via Apple
///   Watch"), tagged `apple-health`, provenance chip on the card.
/// - Dedupe by the HK session UUID stored in `structured_data`
///   (`{"kind": "health_import", "hk_uuid": ...}`). Soft-deleted
///   imports count as tombstones — removing a card means it never
///   comes back.
/// - Runs after every successful Health refresh (dashboard open /
///   app foregrounding). No-ops when nothing is new.
enum HealthAutoImporter {
    private static let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "HealthAutoImporter")

    /// Serialization guard — refreshes can stack up (foreground +
    /// dashboard task); only one import pass runs at a time.
    @MainActor private static var isRunning = false

    // MARK: - Pure mapping (unit-tested)

    /// The sessions in `workouts` that have never been imported.
    static func newSessions(
        from workouts: [HealthWorkout],
        existingUUIDs: Set<String>
    ) -> [HealthWorkout] {
        workouts.filter { !existingUUIDs.contains($0.id.uuidString.lowercased()) }
    }

    /// Builds the journal note for one Health session.
    static func note(for workout: HealthWorkout) -> MockNote {
        var parts: [String] = ["\(workout.durationMinutes) min"]
        if let meters = workout.distanceMeters, meters > 100 {
            let usesMiles = Locale.current.measurementSystem == .us
            let value = usesMiles ? meters / 1609.344 : meters / 1000
            parts.append(String(format: "%.1f %@", value, usesMiles ? "mi" : "km"))
        }
        if let kcal = workout.energyKcal, kcal > 0 {
            parts.append("\(Int(kcal.rounded())) kcal")
        }
        parts.append("via \(workout.sourceName)")

        return MockNote(
            occurredAt: workout.start,
            type: .activity,
            content: .text(
                title: workout.activityName,
                message: AttributedString(parts.joined(separator: " · "))
            ),
            tags: ["apple-health"],
            healthImportUUID: workout.id.uuidString.lowercased()
        )
    }

    // MARK: - Import pass

    @MainActor
    static func importNew(userId: UUID, workouts: [HealthWorkout]) async {
        guard !workouts.isEmpty, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        do {
            let existing = try await NotesRepository.shared.fetchImportedHealthUUIDs(userId: userId)
            let fresh = newSessions(from: workouts, existingUUIDs: existing)
            guard !fresh.isEmpty else { return }

            var inserted = 0
            for workout in fresh {
                do {
                    try await NotesRepository.shared.insert(note(for: workout), userId: userId)
                    inserted += 1
                } catch {
                    log.error("Import failed for \(workout.activityName): \(error.localizedDescription)")
                }
            }
            if inserted > 0 {
                log.info("Auto-imported \(inserted) Health session(s)")
                // Invalidate day caches so timelines pick the new cards
                // up on next look; refresh the visible day immediately.
                TimelineStore.shared.clearDayCache()
                TimelineStore.shared.refreshCurrentDay()
            }
        } catch {
            log.error("Import pass failed: \(error.localizedDescription)")
        }
    }
}
