import SwiftUI
import UIKit

/// A note type the user made: a row in `note_types` that's theirs.
struct CustomNoteType: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    /// SF Symbol name.
    var icon: String
    /// `"#RRGGBB"`, one of `colors` unless another version of the app has more.
    var colorHex: String
    var createdAt = Date.now

    var noteType: NoteType { .custom(id) }

    var color: Color { Self.color(hex: colorHex) }

    static func color(hex: String) -> Color {
        let known = colors.first { $0.light.caseInsensitiveCompare(hex) == .orderedSame }
        return (known ?? Swatch(id: hex, name: "", light: hex, dark: hex)).color()
    }

    /// `icon`, or a plain one if this iOS doesn't have it.
    var symbol: String {
        let isKnown = Self.icons.contains { $0.symbol == icon } || UIImage(systemName: icon) != nil
        return isKnown ? icon : "note.text"
    }

    // MARK: - Names

    static let limit = 20
    static let maxNameLength = 24

    /// The name as it's saved: no stray spaces or line breaks.
    static func cleaned(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The same for names that only differ in case or spacing.
    static func canonicalName(_ name: String) -> String { cleaned(name).lowercased() }

    /// Names that would read as one of the app's own types.
    static let builtInNames = Set(NoteType.builtIn.flatMap { [canonicalName($0.title), canonicalName($0.logTitle)] })

    // MARK: - Looks

    struct Icon: Hashable, Identifiable {
        let symbol: String
        /// For VoiceOver.
        let label: String
        var id: String { symbol }
    }

    static let icons: [Icon] = [
        Icon(symbol: "leaf", label: "Leaf"),
        Icon(symbol: "guitars", label: "Guitar"),
        Icon(symbol: "paperplane", label: "Paper plane"),
        Icon(symbol: "paintbrush", label: "Paintbrush"),
        Icon(symbol: "cup.and.saucer", label: "Cup"),
        Icon(symbol: "heart", label: "Heart"),
        Icon(symbol: "house", label: "House"),
        Icon(symbol: "music.note", label: "Music note"),
        Icon(symbol: "camera", label: "Camera"),
        Icon(symbol: "star", label: "Star"),
        Icon(symbol: "sun.max", label: "Sun"),
        Icon(symbol: "pencil", label: "Pencil"),
        Icon(symbol: "person.2", label: "People"),
        Icon(symbol: "briefcase", label: "Briefcase"),
        Icon(symbol: "graduationcap", label: "Graduation cap"),
        Icon(symbol: "cart", label: "Shopping cart"),
        Icon(symbol: "car", label: "Car"),
        Icon(symbol: "airplane", label: "Airplane"),
        Icon(symbol: "gamecontroller", label: "Game controller"),
        Icon(symbol: "film", label: "Film"),
        Icon(symbol: "hammer", label: "Hammer"),
        Icon(symbol: "gift", label: "Gift"),
        Icon(symbol: "cross.case", label: "First aid kit"),
        Icon(symbol: "lightbulb", label: "Light bulb"),
    ]

    /// Every light value is dark enough, and every dark one light enough, for
    /// the icon drawn on it.
    static let colors: [Swatch] = [
        Swatch(id: "type.green", name: "Green", light: "#4E7A66", dark: "#7FAE98"),
        Swatch(id: "type.blue", name: "Blue", light: "#2F6E8A", dark: "#6BA7C2"),
        Swatch(id: "type.navy", name: "Navy", light: "#3E4A64", dark: "#7F8FAB"),
        Swatch(id: "type.purple", name: "Purple", light: "#7A4F86", dark: "#B08ABB"),
        Swatch(id: "type.pink", name: "Pink", light: "#B8405E", dark: "#E07F97"),
        Swatch(id: "type.rust", name: "Rust", light: "#A0522D", dark: "#D48A64"),
        Swatch(id: "type.ochre", name: "Ochre", light: "#946A12", dark: "#CFA449"),
        Swatch(id: "type.olive", name: "Olive", light: "#5F6E3A", dark: "#9CAC72"),
        Swatch(id: "type.gray", name: "Gray", light: "#5E6B64", dark: "#9AA8A0"),
        Swatch(id: "type.rose", name: "Rose", light: "#A8475A", dark: "#D68A99"),
        Swatch(id: "type.teal", name: "Teal", light: "#256B6B", dark: "#63A8A8"),
        Swatch(id: "type.brown", name: "Brown", light: "#6B4A3A", dark: "#AD8B79"),
    ]
}
