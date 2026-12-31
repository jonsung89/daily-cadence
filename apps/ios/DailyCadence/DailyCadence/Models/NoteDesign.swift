import Foundation
import OSLog

/// A drawn background for a note, saved as a swatch id like `design.kittens`.
struct NoteDesign: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    /// The paper color under the drawing, in light and dark mode.
    let light: String
    let dark: String
    /// Lined and dotted papers are a small tile, not a full page.
    let repeats: Bool?
    /// How tall the main drawing is on its page. A short, wide card makes the
    /// art smaller to fit it, so the kittens keep their heads.
    let subjectHeight: CGFloat?
    /// How far the drawing moves up on the note page, clear of the toolbar.
    let pageLift: CGFloat?

    /// The page width the art was drawn for.
    static let pageWidth: CGFloat = 390

    var base: Swatch { Swatch(id: id, name: name, light: light, dark: dark) }
    var imageName: String { "NoteDesigns/" + id.replacingOccurrences(of: "design.", with: "") }
}

/// The designs and soft colors in `Resources/designs.json`.
struct NoteDesignLibrary: Decodable {
    let designs: [NoteDesign]
    let colors: [Swatch]

    static let shared = load()

    func design(id: String) -> NoteDesign? { designs.first { $0.id == id } }
    func color(id: String) -> Swatch? { colors.first { $0.id == id } }

    private static func load() -> NoteDesignLibrary {
        do {
            guard let url = Bundle.main.url(forResource: "designs", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try JSONDecoder().decode(NoteDesignLibrary.self, from: Data(contentsOf: url))
        } catch {
            Logger(subsystem: "com.jonsung.DailyCadence", category: "NoteDesignLibrary")
                .error("Couldn't load designs.json: \(error.localizedDescription)")
            return NoteDesignLibrary(designs: [], colors: [])
        }
    }
}
