import SwiftUI

/// Marker colors for text. Dark mode has its own, deep enough for light words.
enum NoteHighlight: String, CaseIterable, Identifiable {
    case butter, mint, sky, blush, lavender, peach

    var id: String { "highlight.\(rawValue)" }
    var name: String { rawValue.capitalized }

    init?(id: String?) {
        guard let match = Self.allCases.first(where: { $0.id == id }) else { return nil }
        self = match
    }

    var uiColor: UIColor {
        let (light, dark) = switch self {
        case .butter: (0xFBE59A, 0x6B5A20)
        case .mint: (0xC5E9D3, 0x2F5A45)
        case .sky: (0xC6E2F3, 0x2C516B)
        case .blush: (0xF9CDD5, 0x6E3C46)
        case .lavender: (0xDCD0F0, 0x4F4570)
        case .peach: (0xFBD3BC, 0x71462E)
        }
        return UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    var color: Color { Color(uiColor: uiColor) }
}
