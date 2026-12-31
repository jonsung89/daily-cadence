import Foundation

enum LogSuggestions {
    private static let defaultTypes: [NoteType] = [.mood, .meal, .workout, .sleep, .activity, .reminder, .book]

    /// Most used first. `own` are the types the user made: a few of them come
    /// before built-in ones that are used as little.
    static func types(
        from notes: [MockNote], own: [NoteType]? = nil, limit: Int = 7, now: Date = .now
    ) -> [NoteType] {
        let own = own ?? NoteTypeStore.shared.noteTypes
        let candidates: [NoteType] = Array(own.prefix(3)) + defaultTypes + Array(own.dropFirst(3)) + NoteType.builtIn.filter {
            $0 != .general && $0 != .media && !defaultTypes.contains($0)
        }
        var counts: [NoteType: Int] = [:]
        for note in recent(notes, now: now) { counts[note.type, default: 0] += 1 }
        var types = Array(candidates.sorted { counts[$0, default: 0] > counts[$1, default: 0] }.prefix(max(0, limit)))
        // Reminders aren't logged after the fact, so they'd never earn a place by count.
        if !types.isEmpty, !types.contains(.reminder) { types[types.count - 1] = .reminder }
        return types
    }

    static func again(from notes: [MockNote], limit: Int = 6, now: Date = .now) -> [MockNote] {
        let excludedTypes: Set<NoteType> = [.mood, .sleep, .media, .workout, .reminder, .appointment]
        let excludedTitles: Set<String> = ["", "checklist", "list", "photo", "video"]
        var groups: [RepeatKey: (count: Int, newest: MockNote)] = [:]
        for note in recent(notes, now: now) {
            guard !excludedTypes.contains(note.type), note.healthImportUUID == nil, note.cancelledAt == nil else {
                continue
            }
            let title = note.timelineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard !excludedTitles.contains(title) else { continue }
            let key = RepeatKey(type: note.type, title: title)
            let group = groups[key, default: (0, note)]
            groups[key] = (group.count + 1, newer(note, than: group.newest) ? note : group.newest)
        }
        return groups.values.filter { $0.count >= 2 }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return newer($0.newest, than: $1.newest)
        }.prefix(max(0, limit)).map(\.newest)
    }

    private struct RepeatKey: Hashable {
        let type: NoteType
        let title: String
    }

    private static func recent(_ notes: [MockNote], now: Date) -> [MockNote] {
        guard let start = Calendar.current.date(byAdding: .day, value: -60, to: now) else { return [] }
        var seen: Set<UUID> = []
        return notes.filter {
            guard let date = $0.occurredAt, date >= start, date <= now else { return false }
            return seen.insert($0.id).inserted
        }
    }

    private static func newer(_ lhs: MockNote, than rhs: MockNote) -> Bool {
        let lhsDate = lhs.occurredAt ?? .distantPast
        let rhsDate = rhs.occurredAt ?? .distantPast
        if lhsDate != rhsDate { return lhsDate > rhsDate }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
