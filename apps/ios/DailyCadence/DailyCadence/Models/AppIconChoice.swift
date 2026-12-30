import Foundation
import SwiftUI

/// Phase F.1.2.appicon — represents a user-selectable home-screen icon
/// variant. Each case maps 1:1 to one of the primary theme palettes
/// (`PrimaryPaletteRepository`) so the icon picker can show "the same
/// 8 colors as your theme picker" in a familiar order.
///
/// **Main icon.** The sage plant is the project's `AppIcon` set, so its
/// `alternateIconName` is nil. Every other name MUST match a
/// `CFBundleAlternateIcons` key in Info.plist and the bundle-root PNGs
/// that `scripts/render-app-icons.swift` draws.
///
/// **`themeId` contract.** Matches `PrimarySwatch.id` from
/// `Resources/primary-palettes.json` so callers can correlate icon ↔
/// theme without a separate lookup.
enum AppIconChoice: String, CaseIterable, Identifiable, Hashable {
    case sage
    case blush
    case coral
    case mulberry
    case taupe
    case lavender
    case storm
    case teal
    // Phase F.5.planticons — same colors with the journal-pen
    // growing-plant glyph instead of the opening-quote.
    case plantSage, plantBlush, plantCoral, plantMulberry, plantTaupe, plantLavender, plantStorm, plantTeal

    var id: String { rawValue }

    /// True for the growing-plant variants. Used by the picker to
    /// group sections and by `ThemeIconPreview` to render the right
    /// glyph. (Earlier attempts at procedurally-rendered Sun, Spiral,
    /// and Cursive-d families looked computer-drawn and were dropped;
    /// expanding the family count waits on hand-drawn vector assets
    /// from an illustrator.)
    var isPlant: Bool {
        switch self {
        case .plantSage, .plantBlush, .plantCoral, .plantMulberry,
             .plantTaupe, .plantLavender, .plantStorm, .plantTeal:
            return true
        default:
            return false
        }
    }

    /// The alternate-icon name passed to `UIApplication.setAlternateIconName(_:)`.
    /// Nil means the main icon, the sage plant.
    ///
    /// Note: `.blush` returns `"BlushPink"` (not `"Blush"`) — the
    /// original "Blush" name was permanently cached as blank in
    /// Springboard's OS-level icon cache on Jon's dev device after
    /// early-iteration broken builds. Renaming bypasses the poisoned
    /// cache. Functionally identical icon; just a different lookup key.
    var alternateIconName: String? {
        switch self {
        case .sage:     return "QuoteSage"
        case .blush:    return "BlushPink"
        case .coral:    return "Coral"
        case .mulberry: return "Mulberry"
        case .taupe:    return "Taupe"
        case .lavender: return "Lavender"
        case .storm:    return "Storm"
        case .teal:     return "Teal"
        case .plantSage:     return nil
        case .plantBlush:    return "PlantBlush"
        case .plantCoral:    return "PlantCoral"
        case .plantMulberry: return "PlantMulberry"
        case .plantTaupe:    return "PlantTaupe"
        case .plantLavender: return "PlantLavender"
        case .plantStorm:    return "PlantStorm"
        case .plantTeal:     return "PlantTeal"
        }
    }

    /// Display name shown under each picker cell.
    var displayName: String {
        switch self {
        case .sage: return "Sage"
        case .blush: return "Blush"
        case .coral: return "Coral"
        case .mulberry: return "Mulberry"
        case .taupe: return "Taupe"
        case .lavender: return "Lavender"
        case .storm: return "Storm"
        case .teal: return "Teal"
        case .plantSage: return "Sage"
        case .plantBlush: return "Blush"
        case .plantCoral: return "Coral"
        case .plantMulberry: return "Mulberry"
        case .plantTaupe: return "Taupe"
        case .plantLavender: return "Lavender"
        case .plantStorm: return "Storm"
        case .plantTeal: return "Teal"
        }
    }

    /// The primary-theme id (`PrimarySwatch.id`) with this icon's color.
    var themeId: String {
        isPlant ? rawValue.dropFirst("plant".count).lowercased() : rawValue
    }

    /// This icon's design in the color of another theme.
    func matching(themeId: String) -> AppIconChoice? {
        Self.allCases.first { $0.isPlant == isPlant && $0.themeId == themeId }
    }

    /// Reverse lookup for the current alternate-icon name (nil → the main
    /// icon). "PlantSage" was a separate copy of it, still set on phones
    /// that picked it, so an unknown name reads as the main icon too.
    static func from(alternateIconName: String?) -> AppIconChoice {
        allCases.first { $0.alternateIconName == alternateIconName } ?? .plantSage
    }

    /// The plant in a theme's color, for picking both at once during setup.
    static func from(themeId: String) -> AppIconChoice? {
        plantSage.matching(themeId: themeId)
    }
}

// MARK: - Visual rendering

extension AppIconChoice {
    /// The tile's middle color: the light primary in `primary-palettes.json`.
    private var tile: UInt32 {
        switch self {
        case .sage,     .plantSage:     return 0x5A7B6D
        case .blush,    .plantBlush:    return 0xE89BB1
        case .coral,    .plantCoral:    return 0xD67B6F
        case .mulberry, .plantMulberry: return 0x7D3F4D
        case .taupe,    .plantTaupe:    return 0x9E9289
        case .lavender, .plantLavender: return 0x9C8AC0
        case .storm,    .plantStorm:    return 0x6D8AA1
        case .teal,     .plantTeal:     return 0x3F7A7C
        }
    }

    /// The tile runs from a lighter shade at the top to a deeper one at the
    /// bottom, by the same steps for every color. The bundled PNGs match.
    var tileTop: Color { Color(hex: tile + 0x111412) }
    var tileBottom: Color { Color(hex: tile - 0x0B0C0B) }

    /// Glyph color follows the same per-theme rule the renderer used:
    /// - Most tiles: warm cream (#F8F3E8).
    /// - Blush: near-white (#FAFAFA) — visually reads as white on cool pink
    ///   without tripping Springboard's "low color variety = template
    ///   icon → render blank" heuristic that pure #FFFFFF triggered.
    /// - Taupe theme: ink (#2C2620) — taupe glyph on taupe tile would blend.
    var glyphColor: Color {
        switch self {
        case .blush, .plantBlush: return Color(hex: 0xFAFAFA)
        case .taupe, .plantTaupe: return Color(hex: 0x2C2620)
        default:                   return Color(hex: 0xF8F3E8)
        }
    }
}
