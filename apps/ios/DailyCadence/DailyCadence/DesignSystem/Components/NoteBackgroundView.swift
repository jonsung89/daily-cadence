import SwiftUI

/// A note's background, on a card or behind the whole note page.
struct NoteBackgroundView: View {
    /// Where it shows. Each place has its own look for a note without a
    /// background.
    enum Place { case page, timelineCard, boardCard }

    let style: NoteBackgroundStyle
    let type: NoteType
    let place: Place

    @Environment(\.colorScheme) private var colorScheme

    init(style: NoteBackgroundStyle, type: NoteType, place: Place) {
        self.style = style
        self.type = type
        self.place = place
    }

    init(background: MockNote.Background?, type: NoteType, place: Place = .page) {
        self.init(style: NoteBackgroundStyle(background), type: type, place: place)
    }

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            place == .page ? Color.DS.bg1 : Color.DS.bg2
            switch style {
            case .none:
                typeTint
            case .color(let swatch):
                swatch.color()
            case .design(let design):
                NoteDesignArt(design: design, lift: place == .page ? design.pageLift ?? 0 : 0)
                veil(design.base.color())
            case .image(let data, let opacity, let cacheKey):
                if let image = BackgroundImageCache.shared.image(forKey: cacheKey, data: data) {
                    Color.clear.overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                    .opacity(opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder
    private var typeTint: some View {
        switch place {
        case .page:
            type.color.opacity(isDark ? 0.12 : 0.13)
        case .timelineCard:
            EmptyView()
        case .boardCard:
            type.color.tintedCardSurface(
                opacity: NoteType.defaultTintOpacity(for: colorScheme), colorScheme: colorScheme
            )
        }
    }

    /// Fades the drawing into its paper so words stay easy to read.
    private func veil(_ base: Color) -> some View {
        LinearGradient(
            stops: [
                .init(color: base.opacity(isDark ? 0.70 : 0.80), location: 0),
                .init(color: base.opacity(0.60), location: 0.55),
                .init(color: base.opacity(isDark ? 0.45 : 0.50), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .allowsHitTesting(false)
    }
}
