import Testing
@testable import DailyCadence

@MainActor
struct AppIconChoiceTests {
    @Test func everyThemeHasBothIconDesigns() {
        for swatch in PrimaryPaletteRepository.shared.allSwatches() {
            #expect(AppIconChoice.sage.matching(themeId: swatch.id)?.themeId == swatch.id)
            #expect(AppIconChoice.plantTeal.matching(themeId: swatch.id)?.isPlant == true, "Keeps the plant")
        }
        #expect(AppIconChoice.plantSage.matching(themeId: "coral") == .plantCoral)
        #expect(AppIconChoice.coral.matching(themeId: "coral") == .coral, "Nothing to suggest")
    }
}
