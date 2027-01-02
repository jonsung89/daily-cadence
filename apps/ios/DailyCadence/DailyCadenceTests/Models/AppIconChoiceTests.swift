import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct AppIconChoiceTests {
    @Test func themesWithIconsKeepBothDesigns() {
        let colorsWithoutIcons = ["ocean", "forest", "clay", "graphite"]
        for swatch in PrimaryPaletteRepository.shared.allSwatches() {
            if colorsWithoutIcons.contains(swatch.id) {
                #expect(AppIconChoice.from(themeId: swatch.id) == nil)
                continue
            }
            #expect(AppIconChoice.sage.matching(themeId: swatch.id)?.themeId == swatch.id)
            #expect(AppIconChoice.plantTeal.matching(themeId: swatch.id)?.isPlant == true, "Keeps the plant")
        }
        #expect(AppIconChoice.plantSage.matching(themeId: "coral") == .plantCoral)
        #expect(AppIconChoice.coral.matching(themeId: "coral") == .coral, "Nothing to suggest")
    }

    @Test func theMainIconIsTheSagePlant() {
        #expect(AppIconChoice.from(alternateIconName: nil) == .plantSage)
        #expect(AppIconChoice.from(alternateIconName: "PlantSage") == .plantSage, "Its old separate copy")
        #expect(AppIconChoice.from(themeId: "coral") == .plantCoral, "Setup keeps the plant")
    }

    /// iOS refuses a name that isn't listed, or shows a blank icon when its
    /// picture is missing.
    @Test func everyIconIsInTheApp() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let listed = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])
        for choice in AppIconChoice.allCases {
            #expect(AppIconChoice.from(alternateIconName: choice.alternateIconName) == choice)
            guard let name = choice.alternateIconName else { continue }
            #expect(listed[name] != nil, "\(name)")
            #expect(Bundle.main.url(forResource: "\(name)@3x", withExtension: "png") != nil, "\(name)")
        }
    }
}
