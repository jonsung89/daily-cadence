import Foundation
import Testing
@testable import DailyCadence

/// Ranking-rule coverage for `TagSuggestion.suggestions`. The picker
/// view uses the live `TimelineStore` for inputs; these tests pin
/// hand-built fixtures so we can exercise the ranking algorithm
/// independently.
struct TagSuggestionRankerTests {

    private let builtIns = ["dental", "medical", "vision", "car", "home"]

    @Test func emptyInputSurfacesRecentBeforeBuiltIns() {
        // Recent contains "dental" (oldest) + "car" (newest). Recent
        // should appear in newest-first order regardless of how the
        // input list orders them.
        let result = TagSuggestion.suggestions(
            input: "",
            recent: ["dental", "car"],
            historyCounts: [:],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: builtIns
        )
        // Newest-first → "car" before "dental".
        #expect(result.first == .existing("car"))
        #expect(result[1] == .existing("dental"))
    }

    @Test func frequencyOutranksBuiltInsButRecentOutranksFrequency() {
        // "tax" has high history but isn't recent. Built-ins shouldn't
        // surface "dental" before history surfaces "tax".
        let result = TagSuggestion.suggestions(
            input: "",
            recent: ["car"],
            historyCounts: ["tax": 5, "tip": 1],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: builtIns
        )
        // Order: recent ("car"), then frequency ("tax" then "tip"),
        // then built-ins (filtered to those not yet seen).
        #expect(result.first == .existing("car"))
        #expect(result[1] == .existing("tax"))
        #expect(result[2] == .existing("tip"))
        #expect(result[3] == .existing("dental"))
    }

    @Test func typeAwareBoostFlipsHistoryRanking() {
        // Without boost, "tax" (5) outranks "dental" (2). With a
        // 2× boost on dental from typeHistory, dental's score becomes
        // 2 + 2*2 = 6, edging tax (5).
        let result = TagSuggestion.suggestions(
            input: "",
            recent: [],
            historyCounts: ["tax": 5, "dental": 2],
            typeHistoryCounts: ["dental": 2],
            currentTags: [],
            builtIns: []
        )
        #expect(result.first == .existing("dental"))
        #expect(result[1] == .existing("tax"))
    }

    @Test func substringMatchFiltersAcrossSources() {
        // Input "den" should match "dental" from any source while
        // hiding non-matching tags.
        let result = TagSuggestion.suggestions(
            input: "den",
            recent: ["car"],  // doesn't match
            historyCounts: ["tax": 5],  // doesn't match
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: builtIns
        )
        // Only "dental" (built-in) matches the prefix, plus a
        // create-new for the typed-but-non-existing "den".
        #expect(result.contains(.existing("dental")))
        #expect(result.contains(.createNew("den")))
        #expect(!result.contains(.existing("car")))
        #expect(!result.contains(.existing("tax")))
    }

    @Test func currentTagsExcludedFromSuggestions() {
        // "dental" is already on the note. The ranker shouldn't suggest
        // re-adding it from any source.
        let result = TagSuggestion.suggestions(
            input: "",
            recent: ["dental"],
            historyCounts: ["dental": 10],
            typeHistoryCounts: ["dental": 10],
            currentTags: ["dental"],
            builtIns: builtIns
        )
        #expect(!result.contains(.existing("dental")))
    }

    @Test func createNewAppearsForValidNewInput() {
        // Empty history + input "newtag" — the create-new row must
        // appear for the user to add it.
        let result = TagSuggestion.suggestions(
            input: "newtag",
            recent: [],
            historyCounts: [:],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: []
        )
        #expect(result.contains(.createNew("newtag")))
    }

    @Test func createNewSkipsWhenInputMatchesExistingResult() {
        // Input "den" matches "dental" — but since "den" itself isn't
        // already in the result set, the create-new still appears (the
        // user might want a separate "den" tag distinct from "dental").
        // Verifying the deduplication step: if input matches an
        // EXISTING result entry exactly, no createNew.
        let result = TagSuggestion.suggestions(
            input: "dental",
            recent: ["dental"],
            historyCounts: [:],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: []
        )
        // "dental" is in recent → goes into seen; createNew("dental")
        // gets skipped because seen contains it.
        #expect(result == [.existing("dental")])
    }

    @Test func invalidInputSkipsCreateNew() {
        // "!!!" normalizes to nil → no createNew row.
        let result = TagSuggestion.suggestions(
            input: "!!!",
            recent: [],
            historyCounts: [:],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: builtIns
        )
        #expect(!result.contains(where: {
            if case .createNew = $0 { return true } else { return false }
        }))
    }

    @Test func frequencyTiesBreakAlphabetically() {
        // Two tags with identical scores — order must be deterministic
        // across runs. Alphabetical tie-break means "bills" before "car".
        let result = TagSuggestion.suggestions(
            input: "",
            recent: [],
            historyCounts: ["car": 3, "bills": 3],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: []
        )
        #expect(result == [.existing("bills"), .existing("car")])
    }

    @Test func recentCapsAtFiveEntries() {
        // Spec §5.3 — recent is "last 5". A longer recent list should
        // surface only the 5 newest in the result.
        let result = TagSuggestion.suggestions(
            input: "",
            recent: ["a", "b", "c", "d", "e", "f", "g"],  // newest = "g"
            historyCounts: [:],
            typeHistoryCounts: [:],
            currentTags: [],
            builtIns: []
        )
        let existingTags: [String] = result.compactMap {
            if case .existing(let t) = $0 { return t } else { return nil }
        }
        #expect(existingTags == ["g", "f", "e", "d", "c"])
    }
}
