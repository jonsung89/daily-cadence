import Foundation
import Testing
@testable import DailyCadence

/// Sticky-intent + cascade coverage for `OffsetChipsRow.recomputeOffsets`.
/// The view's onChange handler delegates to that static func; tests
/// exercise it directly without instantiating SwiftUI.
struct OffsetChipsRowTests {

    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    @Test func scheduleChangeWithoutUserEditFollowsCascade() {
        // 3 days from now — cascade suggests [1d, 1h] = [1440, 60].
        let occurredAt = now.addingTimeInterval(60 * 60 * 24 * 3)
        let result = OffsetChipsRow.recomputeOffsets(
            currentOffsets: [],
            userEdited: false,
            newOccurredAt: occurredAt,
            now: now
        )
        #expect(result == [1440, 60])
    }

    @Test func scheduleChangeAfterUserEditPreservesCurrentOffsets() {
        // User explicitly chose just "1 hour before"; moving the date
        // 60 days out (which would otherwise cascade to [1mo, 1w, 1d])
        // must NOT replace their pick.
        let occurredAt = now.addingTimeInterval(60 * 60 * 24 * 60)
        let result = OffsetChipsRow.recomputeOffsets(
            currentOffsets: [60],
            userEdited: true,
            newOccurredAt: occurredAt,
            now: now
        )
        #expect(result == [60])
    }

    @Test func movingAReminderSoonerNeverLeavesItSilent() {
        // "1 day before" on something now 3 hours away can't fire.
        let result = OffsetChipsRow.recomputeOffsets(
            currentOffsets: [1440], userEdited: true,
            newOccurredAt: now.addingTimeInterval(3 * 3600), now: now
        )
        #expect(result == [60, 0])
    }

    @Test func alertsTurnedOffStayOff() {
        let result = OffsetChipsRow.recomputeOffsets(
            currentOffsets: [], userEdited: true,
            newOccurredAt: now.addingTimeInterval(3 * 3600), now: now
        )
        #expect(result.isEmpty)
    }

    @Test func scheduleChangeAcrossHorizonBandsRecascadesWhenNotEdited() {
        // Move from 3 days out (cascade → [1440, 60]) to 60 days out
        // (cascade → [43200, 10080, 1440]). With userEdited = false the
        // recompute follows the new band's suggestion.
        let nextOccurredAt = now.addingTimeInterval(60 * 60 * 24 * 60)
        let result = OffsetChipsRow.recomputeOffsets(
            currentOffsets: [1440, 60],  // prior cascade for 3-day band
            userEdited: false,
            newOccurredAt: nextOccurredAt,
            now: now
        )
        #expect(result == [43_200, 10_080, 1440])
    }

    @Test func presetCoversCascadeMaxOffsets() {
        // Sanity: every offset value the cascade can produce must be
        // toggleable via the chip presets. If someone trims `presets`
        // and forgets a cascade value, the user would see suggested
        // offsets they can't manually un-toggle.
        let cascadeMax: Set<Int> = [43_200, 10_080, 1440, 60, 0]
        #expect(cascadeMax.isSubset(of: Set(OffsetChipsRow.presets)))
    }

    @Test func labelsExistForEveryPreset() {
        // Verify every preset gets a non-fallback label so future
        // additions to `presets` don't ship as `"<n> min before"`.
        let fallbackPattern = " min before"
        for offset in OffsetChipsRow.presets {
            let label = OffsetChipsRow.label(for: offset)
            // The 15-min preset's label legitimately ends with "min before",
            // so check for a *digit* before the suffix to spot the fallback.
            // Acceptable: "15 min before". Fallback: "<bigger number> min before".
            if offset == 15 { continue }
            #expect(!label.hasSuffix(fallbackPattern) || label == "15 min before",
                    "Preset \(offset) hit the fallback label — add a case to OffsetChipsRow.label.")
        }
    }
}
