import Foundation

/// Pure-logic suggestion ranker for the tag picker.
///
/// Spec §5.3 ordering:
///   1. Recently used (newest first, last 5)
///   2. Frequency-ranked from history (with type-aware 2× boost)
///   3. Built-ins (curated starter set)
///   4. Create-new — when typed input is a valid normalized tag and
///      doesn't already match an entry in the result set or the
///      note's current tags.
///
/// Caller (`TagPickerSheet`) gathers the inputs from `TimelineStore`'s
/// loaded notes; this enum stays decoupled from the runtime store so
/// `TagSuggestionRankerTests` can exercise ranking rules with hand-built
/// fixtures.
enum TagSuggestion {
    enum Item: Hashable {
        case existing(String)
        case createNew(String)
    }

    /// Returns suggestion items in display order.
    ///
    /// - Parameters:
    ///   - input: Raw (un-normalized) input from the search field.
    ///     Empty strings surface unfiltered top picks across all sources.
    ///   - recent: Tags this user has applied recently, **oldest-first**.
    ///     The ranker reverses to show newest-first.
    ///   - historyCounts: All-time per-tag use count.
    ///   - typeHistoryCounts: Per-tag use count for the *current note's
    ///     type*. Tags appearing here get a 2× weight bonus, so a
    ///     `medical`-tagged note in an `appointment`-typed history
    ///     out-ranks an equally-used non-appointment tag.
    ///   - currentTags: Tags already on the note being edited. Filtered
    ///     out of suggestions so the picker doesn't propose re-adding
    ///     what's already present.
    ///   - builtIns: Starter set. Defaults to `TagCatalog.builtIn`;
    ///     parameterized so tests can pin a specific list.
    ///   - max: Soft cap on the returned item count.
    static func suggestions(
        input: String,
        recent: [String],
        historyCounts: [String: Int],
        typeHistoryCounts: [String: Int],
        currentTags: [String],
        builtIns: [String] = TagCatalog.builtIn,
        max: Int = 8
    ) -> [Item] {
        let normalizedInput = Tag.normalize(input) ?? ""
        let currentSet = Set(currentTags)

        func matches(_ tag: String) -> Bool {
            normalizedInput.isEmpty || tag.contains(normalizedInput)
        }

        var seen = currentSet
        var result: [Item] = []

        // 1. Recently used — newest first, capped at 5 entries before filter.
        let recentNewest = Array(recent.reversed().prefix(5))
        for tag in recentNewest where !seen.contains(tag) && matches(tag) {
            result.append(.existing(tag))
            seen.insert(tag)
            if result.count >= max { return result }
        }

        // 2. Frequency from history, with type-aware boost.
        struct Scored {
            let tag: String
            let score: Int
        }
        let historyKeys = Set(historyCounts.keys).union(typeHistoryCounts.keys)
        let scored: [Scored] = historyKeys.compactMap { tag in
            guard !seen.contains(tag), matches(tag) else { return nil }
            let base = historyCounts[tag] ?? 0
            let boost = (typeHistoryCounts[tag] ?? 0) * 2
            let total = base + boost
            guard total > 0 else { return nil }
            return Scored(tag: tag, score: total)
        }
        // Higher score wins; ties break alphabetically for deterministic order.
        let sortedByScore = scored.sorted {
            $0.score != $1.score ? $0.score > $1.score : $0.tag < $1.tag
        }
        for entry in sortedByScore {
            result.append(.existing(entry.tag))
            seen.insert(entry.tag)
            if result.count >= max { return result }
        }

        // 3. Built-ins — only surface those not already shown.
        for tag in builtIns where !seen.contains(tag) && matches(tag) {
            result.append(.existing(tag))
            seen.insert(tag)
            if result.count >= max { return result }
        }

        // 4. Create-new — appears only when the typed input is a valid
        //    normalized tag and doesn't already match an entry in the
        //    result set or in `currentTags`.
        if !normalizedInput.isEmpty, !seen.contains(normalizedInput) {
            result.append(.createNew(normalizedInput))
        }

        return result
    }
}
