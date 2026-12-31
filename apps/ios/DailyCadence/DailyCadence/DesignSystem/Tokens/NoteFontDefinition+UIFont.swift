import CoreText
import UIKit

extension NoteFontDefinition {
    /// `weight` is on the usual 100 to 900 scale.
    func uiFont(size: CGFloat, weight: Int = 400, isItalic: Bool = false) -> UIFont {
        let key = FaceKey(id: id, size: size, weight: weight, isItalic: isItalic)
        if let known = Self.faces[key] { return known }
        FontLoader.registerAll()
        let upright = upright(size: size, weight: weight)
        let font = isItalic ? italic(upright) : upright
        Self.faces[key] = font
        return font
    }

    private struct FaceKey: Hashable {
        let id: String
        let size: CGFloat
        let weight: Int
        let isItalic: Bool
    }

    private static var faces: [FaceKey: UIFont] = [:]

    private func upright(size: CGFloat, weight: Int) -> UIFont {
        let isBold = weight >= 600
        guard source != .system, let postscriptName, let font = UIFont(name: postscriptName, size: size) else {
            let system = UIFont.systemFont(ofSize: size, weight: weight >= 700 ? .bold : isBold ? .semibold : weight >= 500 ? .medium : .regular)
            return system.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? system
        }
        if source == .bundled {
            // One file holds every weight, so a bold trait finds nothing.
            guard weight != 400 else { return font }
            let variation = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
            let wght = 0x7767_6874
            return UIFont(descriptor: font.fontDescriptor.addingAttributes([variation: [wght: weight]]), size: size)
        }
        guard isBold, let bold = font.fontDescriptor.withSymbolicTraits(.traitBold) else { return font }
        return UIFont(descriptor: bold, size: size)
    }

    /// The font's own italic, or its letters slanted when it has none.
    private func italic(_ font: UIFont) -> UIFont {
        let descriptor = font.fontDescriptor
        if source != .bundled,
           let own = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) {
            let match = UIFont(descriptor: own, size: font.pointSize)
            if match.familyName == font.familyName, match.fontDescriptor.symbolicTraits.contains(.traitItalic) { return match }
        }
        let slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return UIFont(descriptor: descriptor.withMatrix(slant), size: font.pointSize)
    }

    private var design: UIFontDescriptor.SystemDesign {
        switch systemDesign {
        case "serif": .serif
        case "rounded": .rounded
        case "monospaced": .monospaced
        default: .default
        }
    }
}
