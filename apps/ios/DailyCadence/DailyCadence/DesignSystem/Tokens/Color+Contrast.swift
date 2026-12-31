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
}

extension Color {
    func tintedCardSurface(opacity: Double, colorScheme: ColorScheme) -> Color {
        let trait = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        let pigment = UIColor(self).resolvedColor(with: trait)
        let surface = UIColor(Color.DS.bg2).resolvedColor(with: trait)
        let weight = CGFloat(opacity)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        var baseR: CGFloat = 0, baseG: CGFloat = 0, baseB: CGFloat = 0
        guard pigment.getRed(&r, green: &g, blue: &b, alpha: nil),
              surface.getRed(&baseR, green: &baseG, blue: &baseB, alpha: nil) else {
            return Color.DS.bg2
        }
        return Color(.sRGB, red: Double(baseR + (r - baseR) * weight),
                     green: Double(baseG + (g - baseG) * weight),
                     blue: Double(baseB + (b - baseB) * weight))
    }
}

extension NoteBackgroundStyle {
    /// Whether light or dark words read best on it, whatever mode the app is in.
    func readableScheme(in scheme: ColorScheme) -> ColorScheme {
        guard case .color(let swatch) = self else { return scheme }
        let background = UIColor(swatch.color())
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        return background.contrastRatio(against: .black) >= background.contrastRatio(against: .white) ? .light : .dark
    }
}

/// Foreground colors shared by card titles, labels, and secondary text.
struct CardForeground {
    let primary: Color
    let secondary: Color
    let tertiary: Color

    static let standard = CardForeground(
        primary: Color.DS.ink,
        secondary: Color.DS.ink.opacity(0.92),
        tertiary: Color.DS.ink.opacity(0.90)
    )

    static func forBackground(_ style: NoteBackgroundStyle, colorScheme: ColorScheme) -> CardForeground {
        // Designs are faded into a paper color that ink reads well on.
        guard case .color(let swatch) = style else { return .standard }
        let trait = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        let background = UIColor(swatch.color()).resolvedColor(with: trait)
        let ink = UIColor(Color.DS.ink).resolvedColor(with: trait)
        let blackRatio = background.contrastRatio(against: .black)
        let whiteRatio = background.contrastRatio(against: .white)
        let inkRatio = background.contrastRatio(against: ink)
        let readable: Color
        if inkRatio >= max(4.5, max(blackRatio, whiteRatio) * 0.8) {
            readable = Color.DS.ink
        } else {
            readable = blackRatio >= whiteRatio ? .black : .white
        }
        return CardForeground(primary: readable, secondary: readable, tertiary: readable)
    }
}
