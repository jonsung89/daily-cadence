import SwiftUI
import UIKit

/// WCAG-based foreground selection for user-picked card backgrounds.
///
/// Full-opacity swatches range from pale sand to cobalt/forest; a fixed
/// ink foreground disappears on the dark ones. The recommended approach
/// (WCAG 2.x): compute the background's relative luminance and pick the
/// candidate foreground with the higher contrast ratio.
extension UIColor {
    /// WCAG relative luminance (sRGB linearized), 0 = black, 1 = white.
    var relativeLuminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func linearize(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// WCAG contrast ratio against another color (1...21).
    func contrastRatio(against other: UIColor) -> CGFloat {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let lighter = max(l1, l2), darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// True when light (near-white) text reads better on this color
    /// than dark ink does.
    var prefersLightForeground: Bool {
        let ink = UIColor(hex: 0x2C2620)        // Color.DS.ink light value
        let cream = UIColor(hex: 0xF7F4EF)      // near bg-1 light
        return contrastRatio(against: cream) > contrastRatio(against: ink)
    }
}

/// Per-card foreground palette derived from the card's effective
/// background. `standard` keeps the design-system ink; `light` swaps to
/// warm near-white for dark swatches.
struct CardForeground {
    let primary: Color      // titles, exercise names
    let secondary: Color    // body text
    let tertiary: Color     // captions, aggregates

    static let standard = CardForeground(
        primary: Color.DS.ink,
        secondary: Color.DS.ink.opacity(0.75),
        tertiary: Color.DS.ink.opacity(0.7)
    )

    static let light = CardForeground(
        primary: Color(hex: 0xF9F6F1),
        secondary: Color(hex: 0xF9F6F1).opacity(0.85),
        tertiary: Color(hex: 0xF9F6F1).opacity(0.75)
    )

    /// Foreground palette for a card background style, resolved in the
    /// given color scheme. Only full-opacity user swatches can go dark
    /// enough to need the light palette; type-tint defaults and image
    /// backgrounds (which carry their own gradient scrim) keep ink.
    static func forBackground(_ style: NoteBackgroundStyle, colorScheme: ColorScheme) -> CardForeground {
        guard case .color(let swatch) = style else { return .standard }
        let trait = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        let resolved = UIColor(swatch.color()).resolvedColor(with: trait)
        return resolved.prefersLightForeground ? .light : .standard
    }
}
