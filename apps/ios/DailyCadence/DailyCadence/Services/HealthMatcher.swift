import Foundation

/// One real workout. Two devices worn at once each write their own to Apple
/// Health; those are put together here.
struct HealthSession: Hashable, Identifiable {
    /// The fullest recording first.
    let recordings: [HealthWorkout]

    private var main: HealthWorkout { recordings[0] }

    var id: String { main.healthId }
    var ids: Set<String> { Set(recordings.map(\.healthId)) }
    var start: Date { main.start }
    var end: Date { main.end }
    var activityName: String { main.activityName }
    var systemImage: String { main.systemImage }
    var sourceName: String {
        var names: [String] = []
        for name in recordings.map(\.sourceName) where !names.contains(name) { names.append(name) }
        return names.joined(separator: ", ")
    }

    var summary: HealthSummary {
        func first<T>(_ value: (HealthWorkout) -> T?) -> T? { recordings.lazy.compactMap(value).first }
        // All heart numbers from one recording, so the average fits the graph.
        let heart = recordings.first { $0.averageHeartRate != nil }
        return HealthSummary(
            sessionId: id,
            source: sourceName,
            minutes: main.durationMinutes,
            kcal: first(\.energyKcal).flatMap { $0 > 0 ? Int($0.rounded()) : nil },
            distanceMeters: first(\.distanceMeters),
            averageHeartRate: heart?.averageHeartRate.map { Int($0.rounded()) },
            maxHeartRate: heart?.maxHeartRate.map { Int($0.rounded()) },
            heartRates: heart?.heartRates
        )
    }
}

extension HealthWorkout {
    /// As stored in `hk_uuid`.
    var healthId: String { id.uuidString.lowercased() }
}

/// Decides which note each Health session belongs to, so a workout that was
/// both written down and recorded by a device is one card and not two.
enum HealthMatcher {

    struct Plan: Equatable {
        /// Notes to add a session's numbers to.
        var links: [Link] = []
        /// Sessions that get a card of their own.
        var imports: [HealthSession] = []
        /// Cards made for a session that now belongs to another note.
        var redundant: [MockNote] = []

        struct Link: Equatable {
            let note: MockNote
            let session: HealthSession
        }
    }

    /// Recordings of the same workout by different devices, put together.
    static func sessions(from workouts: [HealthWorkout]) -> [HealthSession] {
        var groups: [[HealthWorkout]] = []
        for workout in workouts.sorted(by: { isFuller($0, $1) }) {
            let match = groups.firstIndex { group in
                // One device doesn't record the same workout twice.
                !group.contains { $0.sourceName == workout.sourceName }
                    && overlap(group[0].start, group[0].end, workout.start, workout.end)
                        >= max(group[0].length, workout.length) / 2
                    && workout.length > 0
            }
            if let match { groups[match].append(workout) } else { groups.append([workout]) }
        }
        return groups.map(HealthSession.init).sorted { $0.start > $1.start }
    }

    /// - Parameter knownIds: Every session id the account has a note for,
    ///   deleted ones included. Those never get a new card.
    static func plan(sessions: [HealthSession], notes: [MockNote], knownIds: Set<String>) -> Plan {
        var plan = Plan()
        var waiting: [(session: HealthSession, cards: [MockNote])] = []

        for session in sessions {
            let holders = notes.filter { $0.healthImportUUID.map(session.ids.contains) == true }
            if let owner = holders.first(where: { !isUntouchedImport($0) }) {
                if needsNumbers(owner, from: session) { plan.links.append(.init(note: owner, session: session)) }
            } else {
                waiting.append((session, holders))
            }
        }

        // The closest pairs first, each note and session used once.
        let pairs = waiting.indices.flatMap { index in
            notes.compactMap { note in
                distance(from: note, to: waiting[index].session).map { (index: index, note: note, distance: $0) }
            }
        }.sorted { $0.distance < $1.distance }
        var owners: [Int: MockNote] = [:]
        var taken = Set<UUID>()
        for pair in pairs where owners[pair.index] == nil && !taken.contains(pair.note.id) {
            owners[pair.index] = pair.note
            taken.insert(pair.note.id)
        }

        for (index, item) in waiting.enumerated() {
            if let owner = owners[index] {
                plan.links.append(.init(note: owner, session: item.session))
                plan.redundant += item.cards
            } else if let card = item.cards.first {
                if needsNumbers(card, from: item.session) { plan.links.append(.init(note: card, session: item.session)) }
                // Two devices used to make two cards.
                plan.redundant += item.cards.dropFirst()
            } else if item.session.ids.isDisjoint(with: knownIds) {
                plan.imports.append(item.session)
            }
        }
        return plan
    }

    /// How far a workout the user wrote is from a session, in seconds, or
    /// `nil` when they aren't the same workout.
    static func distance(from note: MockNote, to session: HealthSession) -> TimeInterval? {
        guard note.type == .workout || note.hasWorkoutDetails,
              note.healthImportUUID == nil, note.details?.healthHidden != true,
              note.cancelledAt == nil, !note.unreadColumns.contains(.structuredData),
              let start = note.occurredAt, session.end > session.start else { return nil }

        if let seconds = note.workoutDurationSeconds, seconds > 0 {
            let end = start.addingTimeInterval(TimeInterval(seconds))
            let shorter = min(TimeInterval(seconds), session.end.timeIntervalSince(session.start))
            guard overlap(start, end, session.start, session.end) >= shorter / 2 else { return nil }
            return abs(start.timeIntervalSince(session.start)) + abs(end.timeIntervalSince(session.end))
        }
        // Only a start: it was opened shortly before, during, or soon after.
        // The walk to the gym isn't the workout.
        if session.activityName == "Walk", note.workoutActivity != "Walking" { return nil }
        guard start >= session.start.addingTimeInterval(-15 * 60),
              start <= session.end.addingTimeInterval(60 * 60) else { return nil }
        return max(0, session.start.timeIntervalSince(start), start.timeIntervalSince(session.end))
    }

    /// `note` with the session's numbers. A workout without an end takes the
    /// session's times; times the user set stay.
    static func linked(_ note: MockNote, to session: HealthSession) -> MockNote {
        var note = note
        if isUntouchedImport(note), case .text(let title, _) = note.content {
            // Older imports wrote the numbers out as text.
            note.content = .text(title: title)
        } else if note.healthImportUUID == nil, (note.workoutDurationSeconds ?? 0) <= 0 {
            note.workoutDurationSeconds = Int(session.end.timeIntervalSince(session.start) / 60) * 60
            if note.notificationOffsets.isEmpty, note.repeatRule == nil { note.occurredAt = session.start }
        }
        var details = note.details ?? NoteDetails()
        details.health = session.summary
        note.details = details
        if note.healthImportUUID == nil { note.healthImportUUID = session.id }
        return note
    }

    /// A card made by the importer that the user hasn't added anything to.
    static func isUntouchedImport(_ note: MockNote) -> Bool {
        guard note.type == .activity, note.healthImportUUID != nil, !note.hasWorkoutDetails,
              note.tags == [importTag], note.pinnedAt == nil, note.background == nil, note.titleStyle == nil,
              note.notificationOffsets.isEmpty, note.unreadColumns.isEmpty,
              note.details?.checklist == nil, note.details?.healthHidden != true,
              case .text(let title, let body) = note.content, activityNames.contains(title) else { return false }
        if body.isEmpty { return true }
        guard body.count == 1, case .paragraph(let text) = body[0].kind else { return false }
        return String(text.characters).wholeMatch(of: /\d+ min( · [\d.,]+ (mi|km))?( · \d+ kcal)? · via [^\n]+/) != nil
    }

    static let importTag = "apple-health"

    private static let activityNames = Set((UInt(1)...100).map { HealthMath.activityPresentation(rawValue: $0).name })
        .union([HealthMath.activityPresentation(rawValue: 3000).name])

    private static func needsNumbers(_ note: MockNote, from session: HealthSession) -> Bool {
        guard note.details?.healthHidden != true, !note.unreadColumns.contains(.structuredData) else { return false }
        return session.summary.completeness > (note.details?.health?.completeness ?? 0)
    }

    private static func overlap(_ aStart: Date, _ aEnd: Date, _ bStart: Date, _ bEnd: Date) -> TimeInterval {
        max(0, min(aEnd, bEnd).timeIntervalSince(max(aStart, bStart)))
    }

    /// A watch over a ring or band, then the one with heart rate, then the longest.
    private static func isFuller(_ a: HealthWorkout, _ b: HealthWorkout) -> Bool {
        if a.isFromWatch != b.isFromWatch { return a.isFromWatch }
        if (a.averageHeartRate != nil) != (b.averageHeartRate != nil) { return a.averageHeartRate != nil }
        if a.length != b.length { return a.length > b.length }
        return a.healthId < b.healthId
    }
}

private extension HealthWorkout {
    var length: TimeInterval { end.timeIntervalSince(start) }
}
