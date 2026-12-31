import SwiftUI

/// A book's cover in its own shape, no taller than `height` and no wider than
/// `maxWidth`. Without a picture it's a plain one with the title on it.
struct BookCoverView: View {
    let title: String
    var author: String?
    let cover: BookCover?
    let height: CGFloat
    var maxWidth: CGFloat = .infinity
    /// Pages and a back cover, for one that stands on its own.
    var isThick = false

    @State private var loaded: UIImage?

    private static let colors: [GoalColor] = [.dusk, .clay, .rose, .moss, .plum, .ochre, .teal]

    var body: some View {
        let image = loaded ?? BookCovers.shared.cached(cover)
        let size = BookCover.size(ratio: image.map { Double($0.size.width / $0.size.height) } ?? cover?.ratio, height: height, maxWidth: maxWidth)
        let radius = max(2, size.height / 45)
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                plain(size)
            }
        }
        .frame(width: size.width, height: size.height)
        // The crease along the spine.
        .overlay(alignment: .leading) {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.22), location: 0), .init(color: .white.opacity(0.2), location: 0.35),
                .init(color: .black.opacity(0.14), location: 0.6), .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: size.width * 0.09)
        }
        .clipShape(.rect(cornerRadii: .init(topLeading: radius / 2, bottomLeading: radius / 2, bottomTrailing: radius, topTrailing: radius)))
        .background(alignment: .leading) { if isThick { pages(size, radius, back: image.map { BookCovers.shared.edge(of: $0) } ?? color.main) } }
        .shadow(color: .black.opacity(isThick ? 0 : 0.2), radius: height / 40, y: height / 60)
        .task(id: cover) {
            loaded = nil
            let image = await BookCovers.shared.image(cover)
            // Another cover may have been picked in the meantime.
            if !Task.isCancelled { loaded = image }
        }
        .accessibilityHidden(true)
    }

    private func pages(_ size: CGSize, _ radius: CGFloat, back: Color) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: radius)
                .fill(back)
                .frame(width: size.width + 9, height: size.height)
            LinearGradient(colors: [Color(hex: 0xD9D0BE), Color(hex: 0xF6F0E2), Color(hex: 0xE4DCCB)], startPoint: .leading, endPoint: .trailing)
                .frame(width: size.width + 6, height: size.height - 5)
        }
    }

    /// The same book always gets the same color.
    private var color: GoalColor {
        let seed = title.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }
        return Self.colors[seed % Self.colors.count]
    }

    private func plain(_ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.DS.serif(size: max(8, size.width * 0.15), weight: .bold))
                .minimumScaleFactor(0.5)
            Spacer(minLength: 2)
            if let author, size.width > 60 {
                Text(author).font(.DS.sans(size: max(7, size.width * 0.085), weight: .medium)).lineLimit(2).minimumScaleFactor(0.7)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(.leading, size.width * 0.15)
        .padding(.trailing, size.width * 0.08)
        .padding(.vertical, size.width * 0.12)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(color.main)
        // Drawn to the size of the cover, not to the reader's text size.
        .dynamicTypeSize(.large)
    }
}

extension NoteDetails {
    /// The book a card shows, unless it's set to words only.
    func bookOnCard(_ type: NoteType) -> BookCover? { type == .book && cardShows != .words ? cover : nil }

    func showsOnlyCover(_ type: NoteType) -> Bool { bookOnCard(type) != nil && cardShows == .cover }
}

/// A card's title and author next to the book's cover. What the user wrote
/// goes below at full width, so it never wraps around the cover.
struct BookCardHeading<Words: View>: View {
    let title: String
    let details: NoteDetails?
    let type: NoteType
    let height: CGFloat
    let maxWidth: CGFloat
    @ViewBuilder let words: () -> Words

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let cover = details?.bookOnCard(type) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                BookCoverView(title: title, author: details?.author, cover: cover, height: height, maxWidth: maxWidth)
                words()
            }
            .padding(.vertical, 4)
        } else {
            words()
        }
    }
}

/// Just the cover, in the middle of the card.
struct BookCoverCard: View {
    let title: String
    let details: NoteDetails?
    let height: CGFloat
    let maxWidth: CGFloat

    var body: some View {
        BookCoverView(title: title, author: details?.author, cover: details?.cover, height: height, maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, details?.author].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
    }
}
