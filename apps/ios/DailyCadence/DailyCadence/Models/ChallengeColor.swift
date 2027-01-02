import SwiftUI

/// The color of a challenge's pages. The names are what's stored.
enum ChallengeColor: String, Codable, CaseIterable, Identifiable {
    case pink, berry, lilac, sage, ocean, forest, clay, graphite

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// The circle to pick it by.
    var swatch: Color {
        Color(hex: [.pink: 0xF0A9BB, .berry: 0x8E3A5C, .lilac: 0xB9A9D6, .sage: 0x8FB09F, .ocean: 0x5B95B3, .forest: 0x3F6B4F, .clay: 0xC47A56, .graphite: 0x5C6068][self] ?? 0)
    }

    /// Top of the page behind everything. It fades into `bottom` by the middle.
    var top: Color { role(0) }
    var bottom: Color { role(1) }
    var card: Color { role(2) }
    /// Behind icons, and the part of a ring that isn't filled.
    var tint: Color { role(3) }
    /// Buttons, filled rings and icons.
    var accent: Color { role(4) }
    var ink: Color { role(5) }
    var secondary: Color { role(6) }
    /// Words on `accent`.
    var onAccent: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2A101A) : .white }) }

    /// Page background.
    var background: LinearGradient {
        LinearGradient(stops: [.init(color: top, location: 0), .init(color: bottom, location: 0.46)], startPoint: .top, endPoint: .bottom)
    }

    /// The four sticky note papers, the same in light and dark. Words on them
    /// are always `noteInk`, and marks `noteMark`.
    var notes: [Color] {
        let own = UIColor(hex: [.pink: 0xF4C1CE, .berry: 0xAE7189, .lilac: 0xCDC1E1, .sage: 0xAEC6BA, .ocean: 0x89B3C8, .forest: 0x759480, .clay: 0xD49F85, .graphite: 0x8A8D93][self] ?? 0)
        return [Color(own)] + [0x9AD6DD, 0xC3D683, 0xF7EECB].map { Color(hex: $0) }
    }
    static let noteInk = Color(hex: 0x24346B)
    var noteMark: Color { Color(hex: Self.light[self]?[4] ?? 0) }

    /// `top`, `bottom`, `card`, `tint`, `accent`, `ink` and `secondary`.
    private static let light: [ChallengeColor: [UInt32]] = [
        .pink: [0xF7CCD6, 0xFDECEF, 0xFFF9F9, 0xF8D9E0, 0x8F2848, 0x3B1A26, 0x7B505E],
        .berry: [0xE3B6C6, 0xF6E3EA, 0xFFFAFB, 0xEED0DB, 0x70173D, 0x33121F, 0x744A5A],
        .lilac: [0xD9CDEB, 0xF2EDF9, 0xFDFCFF, 0xE5DCF3, 0x573C86, 0x271B3A, 0x675A7C],
        .sage: [0xCFDFD6, 0xEEF4F0, 0xFCFEFD, 0xDCE8E1, 0x3F6152, 0x22302A, 0x566A60],
        .ocean: [0xC3DAE6, 0xEBF3F7, 0xFBFDFE, 0xD6E5ED, 0x1F5673, 0x1B2F3B, 0x50656F],
        .forest: [0xC6D6BD, 0xEDF2E8, 0xFCFDFA, 0xD9E5D1, 0x2F5A3C, 0x1F2D22, 0x54654F],
        .clay: [0xEFCDB9, 0xFAEFE8, 0xFFFCFA, 0xF3DCCF, 0x8A4425, 0x3A2318, 0x76594B],
        .graphite: [0xD3D6DA, 0xF1F2F4, 0xFDFDFE, 0xE1E4E7, 0x33383F, 0x20242A, 0x5B616A],
    ]
    private static let dark: [ChallengeColor: [UInt32]] = [
        .pink: [0x3A1A26, 0x241118, 0x43212E, 0x5A2C3C, 0xF5A8BC, 0xFDEEF1, 0xD9AEBB],
        .berry: [0x4A1630, 0x260C18, 0x4E1D34, 0x6A2A48, 0xEE9DBB, 0xFDEAF1, 0xDBA9BD],
        .lilac: [0x2F2347, 0x191226, 0x372A51, 0x4A3A6B, 0xC9B3F2, 0xF4EFFD, 0xBFB0D6],
        .sage: [0x21332B, 0x131C18, 0x283B33, 0x365145, 0x9FC4B3, 0xEEF3EF, 0xA9BDB3],
        .ocean: [0x173442, 0x0E1E27, 0x1F3C4B, 0x2D5266, 0x93C9E3, 0xEAF4F9, 0xA5BFCC],
        .forest: [0x1D3223, 0x111C14, 0x25392B, 0x365440, 0xA5CF9F, 0xEFF5EC, 0xAEBFA9],
        .clay: [0x43261A, 0x23140E, 0x482C20, 0x643E2D, 0xF0AB88, 0xFBF0EA, 0xD3B3A3],
        .graphite: [0x2B2F35, 0x15171A, 0x2E3238, 0x444A52, 0xD3D8DE, 0xF3F4F6, 0xAEB4BC],
    ]

    private func role(_ index: Int) -> Color {
        let (light, dark) = (Self.light[self]?[index] ?? 0, Self.dark[self]?[index] ?? 0)
        return Color(UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}
