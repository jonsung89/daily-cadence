import Foundation

/// Suggests tags for a note based on its title text — the "feels
/// smart without ML" win Jon called out in the planning conversation.
///
/// Two matchers, combined and ranked:
///   1. **Synonym table** — hand-curated map of common words to
///      canonical tags. Catches semantic relations that aren't a
///      direct string match (e.g., "tooth" → `dental`, "doctor" →
///      `medical`, "glasses" → `vision`).
///   2. **Substring match** against (built-ins ∪ user history). A
///      title that mentions "dental cleaning" already-tagged-with-
///      dental in past notes ranks `dental` even higher.
///
/// Returns up to `max` suggestions, ranked: history-match >
/// synonym-match > built-in-match. Already-applied tags
/// (`currentTags`) are filtered out.
///
/// Pure / static so `TagAutoSuggesterTests` can verify ranking
/// rules with hand-built history sets. Spec §5.4.
enum TagAutoSuggester {

    /// Hand-curated word → canonical-tag map. Keys are lowercase
    /// matches against tokenized title words. Values must be valid
    /// tags (passed through `Tag.normalize` shape — lowercase,
    /// hyphens, no spaces).
    ///
    /// Kept lean: only words that wouldn't catch via direct
    /// substring matching. ("dental" → `dental` is implicit; only
    /// add an entry when the word is *semantically* related but
    /// *lexically* distinct.)
    static let synonyms: [String: String] = [
        // Dental
        "tooth": "dental",
        "teeth": "dental",
        "dentist": "dental",
        "hygienist": "dental",
        "cleaning": "dental",

        // Medical
        "doctor": "medical",
        "dr": "medical",
        "physician": "medical",
        "physical": "medical",
        "checkup": "medical",

        // Vision
        "glasses": "vision",
        "lenses": "vision",
        "optometrist": "vision",
        "eyewear": "vision",

        // Car
        "vehicle": "car",
        "automobile": "car",
        "oil": "car",
        "tire": "car",

        // Bills
        "bill": "bills",
        "utility": "bills",

        // Travel
        "vacation": "travel",
        "flight": "travel",
        "trip": "travel",
    ]

    /// Returns up to `max` suggested tags for the given title text.
    /// Empty input returns empty (no chip rendered).
    ///
    /// - Parameters:
    ///   - title: Raw title text from the editor.
    ///   - currentTags: Tags already on the note. Filtered out.
    ///   - historyTags: All distinct tags the user has used on prior
    ///     notes. Used both for substring matching and for ranking
    ///     boost (tags the user actually uses are weighted higher).
    ///   - builtIns: Starter set. Defaults to `TagCatalog.builtIn`.
    ///   - max: Soft cap on returned count. Spec recommends 1–2.
    static func suggestions(
        from title: String,
        currentTags: [String],
        historyTags: Set<String>,
        builtIns: [String] = TagCatalog.builtIn,
        max: Int = 2
    ) -> [String] {
        let normalized = title.lowercased()
        guard !normalized.isEmpty else { return [] }

        // Split on non-alphanumeric so "Dr. Park" → ["dr", "park"]
        // and "tax-2026" → ["tax", "2026"].
        let words = normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        guard !words.isEmpty else { return [] }

        let currentSet = Set(currentTags)
        let builtInSet = Set(builtIns)

        struct Candidate { let tag: String; let score: Int }
        var seen: Set<String> = []
        var candidates: [Candidate] = []

        // 1. Synonym matches.
        for word in words {
            guard let canonical = synonyms[word],
                  !currentSet.contains(canonical),
                  !seen.contains(canonical)
            else { continue }
            let inHistory = historyTags.contains(canonical)
            let inBuiltIns = builtInSet.contains(canonical)
            // Synonym base score is high since the user wrote a word
            // that's semantically related; history-presence tops it
            // for tags the user actually uses.
            let score = 50 + (inHistory ? 100 : 0) + (inBuiltIns ? 10 : 0)
            candidates.append(Candidate(tag: canonical, score: score))
            seen.insert(canonical)
        }

        // 2. Word match against history + built-ins. Whole-word (plus a
        // cheap plural rule and hyphen-component splitting for tags
        // like `pets-vet`) — NOT substring. Substring matching produced
        // false positives on morphological cousins: "workout" contains
        // "work", so every workout note nagged with `#work`.
        for tag in historyTags.union(builtInSet) {
            guard !currentSet.contains(tag),
                  !seen.contains(tag)
            else { continue }
            let isWordMatch = words.contains { word in
                Self.matches(word: word, tag: tag)
            }
            guard isWordMatch else { continue }
            let inHistory = historyTags.contains(tag)
            let inBuiltIns = builtInSet.contains(tag)
            let score = (inHistory ? 100 : 0) + (inBuiltIns ? 10 : 0)
            candidates.append(Candidate(tag: tag, score: score))
            seen.insert(tag)
        }

        // Rank by score desc; tie-break alphabetically for determinism.
        return candidates
            .sorted {
                $0.score != $1.score ? $0.score > $1.score : $0.tag < $1.tag
            }
            .prefix(max)
            .map(\.tag)
    }

    /// Whole-word tag matching with a cheap plural rule. A title word
    /// matches a tag when it equals the tag, differs only by a trailing
    /// "s", or equals one of a hyphenated tag's components ("vet" →
    /// `pets-vet`). Deliberately NOT substring containment.
    static func matches(word: String, tag: String) -> Bool {
        if wordEqualsWithPlural(word, tag) { return true }
        if tag.contains("-") {
            return tag.split(separator: "-").contains { component in
                wordEqualsWithPlural(word, String(component))
            }
        }
        return false
    }

    private static func wordEqualsWithPlural(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a == b + "s" || b == a + "s" { return true }
        return false
    }
}
