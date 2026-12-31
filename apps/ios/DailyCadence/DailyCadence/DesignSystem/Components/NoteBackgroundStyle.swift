import Foundation

/// What a note's saved background looks like once its id is looked up.
enum NoteBackgroundStyle: Equatable {
    /// The note type's own tint.
    case none
    case color(Swatch)
    case design(NoteDesign)
    /// `cacheKey` is the saved photo's id, used by `BackgroundImageCache`.
    /// `nil` for a photo that hasn't been uploaded yet.
    case image(data: Data, opacity: Double, cacheKey: String?)

    /// An id this version doesn't know shows as `.none`. The note keeps it,
    /// so a newer version still shows it.
    init(_ background: MockNote.Background?) {
        switch background {
        case nil:
            self = .none
        case .color(let id):
            if let design = NoteDesignLibrary.shared.design(id: id) {
                self = .design(design)
            } else if let swatch = NoteDesignLibrary.shared.color(id: id) ?? PaletteRepository.shared.swatch(id: id) {
                self = .color(swatch)
            } else {
                self = .none
            }
        case .image(let image):
            self = .image(data: image.imageData, opacity: image.opacity, cacheKey: image.cacheKey)
        }
    }

    /// Leaves room to see a drawing on a card with only a few words.
    func minCardHeight(_ height: CGFloat) -> CGFloat? {
        if case .design(let design) = self, design.repeats != true { return height }
        return nil
    }
}
