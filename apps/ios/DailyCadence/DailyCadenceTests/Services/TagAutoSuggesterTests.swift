import Foundation
import Testing
@testable import DailyCadence

/// Coverage for the synonym-table + substring-match auto-suggester.
/// The user-facing payoff (a "Suggested: #dental" chip popping up
/// when the user types "Dental cleaning") only feels good if the
/// ranking rules are right; these tests pin the behavior.
struct TagAutoSuggesterTests {

    @Test func emptyTitleProducesNoSuggestions() {
        let result = TagAutoSuggester.suggestions(
            from: "",
            currentTags: [],
            historyTags: ["dental"]
        )
        #expect(result.isEmpty)
    }

    @Test func synonymMatchSuggestsCanonicalTag() {
        // "tooth" → `dental` via the synonym table even though
        // "tooth" doesn't substring-match "dental".
        let result = TagAutoSuggester.suggestions(
            from: "Lost a tooth",
            currentTags: [],
            historyTags: []
        )
        #expect(result.contains("dental"))
    }

    @Test func substringMatchAgainstHistorySuggestsTag() {
        // Title contains "dental" — direct substring match against a
        // user-history tag. No synonym needed.
        let result = TagAutoSuggester.suggestions(
            from: "Dental cleaning at Dr Park",
            currentTags: [],
            historyTags: ["dental", "dr-park"]
        )
        #expect(result.first == "dental")
    }

    @Test func historyMatchOutranksBuiltInOnlyMatch() {
        // Both `medical` and `dental` could match (via synonyms);
        // `medical` is in user history, `dental` is only in built-ins.
        // History match should rank first.
        let result = TagAutoSuggester.suggestions(
            from: "Doctor visit, also tooth cleaning",
            currentTags: [],
            historyTags: ["medical"],
            max: 2
        )
        #expect(result.first == "medical")
    }

    @Test func currentTagsExcluded() {
        // User already has "dental" — auto-suggest must not propose
        // re-adding it.
        let result = TagAutoSuggester.suggestions(
            from: "Dental cleaning",
            currentTags: ["dental"],
            historyTags: ["dental"]
        )
        #expect(!result.contains("dental"))
    }

    @Test func capRespectsMax() {
        let result = TagAutoSuggester.suggestions(
            from: "Doctor and dental and travel",
            currentTags: [],
            historyTags: ["medical", "dental", "travel"],
            max: 2
        )
        #expect(result.count <= 2)
    }

    @Test func tieBreakAlphabetical() {
        // No history, no built-in difference — both come from
        // synonym matches with same score. Alphabetical order
        // should win for determinism.
        let result = TagAutoSuggester.suggestions(
            from: "Doctor with glasses",
            currentTags: [],
            historyTags: [],
            builtIns: [],
            max: 2
        )
        // "medical" < "vision" alphabetically.
        #expect(result == ["medical", "vision"])
    }

    @Test func tokensSplitOnPunctuation() {
        // "Dr." with the period should still resolve via the synonym
        // table — non-letter chars split tokens.
        let result = TagAutoSuggester.suggestions(
            from: "Saw Dr. Park",
            currentTags: [],
            historyTags: []
        )
        #expect(result.contains("medical"))
    }

    @Test func caseInsensitive() {
        let result = TagAutoSuggester.suggestions(
            from: "DENTAL CLEANING",
            currentTags: [],
            historyTags: []
        )
        #expect(result.contains("dental"))
    }

    @Test func noSubstringFalsePositives() {
        // "workout" must NOT suggest `work` (regression: the substring
        // matcher fired on every workout note because "workout"
        // contains "work"). Same class: "billboard" must not suggest
        // `bills`.
        let workout = TagAutoSuggester.suggestions(
            from: "Night workout",
            currentTags: [],
            historyTags: ["work"]
        )
        #expect(!workout.contains("work"))

        let billboard = TagAutoSuggester.suggestions(
            from: "Billboard photo",
            currentTags: [],
            historyTags: []
        )
        #expect(!billboard.contains("bills"))
    }

    @Test func pluralAndHyphenComponentStillMatch() {
        // Plural rule: "bills" tag matches the word "bill" (and the
        // synonym table already covers it — both paths agree).
        let bills = TagAutoSuggester.suggestions(
            from: "Pay the electric bill",
            currentTags: [],
            historyTags: []
        )
        #expect(bills.contains("bills"))

        // Hyphen components: "vet" matches `pets-vet`.
        let vet = TagAutoSuggester.suggestions(
            from: "Vet visit for Miso",
            currentTags: [],
            historyTags: []
        )
        #expect(vet.contains("pets-vet"))

        // Exact word still matches, obviously.
        let exact = TagAutoSuggester.suggestions(
            from: "Work trip prep",
            currentTags: [],
            historyTags: ["work"]
        )
        #expect(exact.contains("work"))
    }
}
