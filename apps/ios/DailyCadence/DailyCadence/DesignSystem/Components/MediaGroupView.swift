import SwiftUI

/// Photos and videos that are laid out together, on a card or in the editor.
struct MediaGroupView: View {
    let blocks: [TextBlock]
    let placement: MediaPlacement
    var cornerRadius: CGFloat = 12
    var mediaTapHandler: MediaTapHandler?
    /// In the editor, a tap picks the photo instead of opening it.
    var onSelect: ((UUID) -> Void)?
    var selected: UUID?
    /// The most photos in a grid. The last one says how many more there are.
    var maxShown: Int?
    /// Between the photos of a grid.
    var gridSpacing: CGFloat = 6
    /// How far a side-scrolling row runs past both sides, to the screen's edges.
    var bleed: CGFloat = 0

    var body: some View {
        switch placement.layout {
        case .full: full
        case .scroll: MediaScrollRow(blocks: blocks, heightRatio: size.scrollRatio, bleed: bleed, tile: tile)
        case .grid: grid
        case .wrap: column
        }
    }

    private var full: some View {
        VStack(spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                if case .media(let payload, let size) = block.kind {
                    InlineMediaBlockView(
                        payload: payload, size: size, cornerRadius: cornerRadius,
                        mediaTapHandler: mediaTapHandler, blockId: block.id,
                        label: Self.label(for: payload, at: index, of: blocks.count),
                        onSelect: onSelect.map { select in { select(block.id) } }, isSelected: selected == block.id
                    )
                }
            }
        }
    }

    private var grid: some View {
        let rows = Self.gridRows(min(blocks.count, maxShown ?? .max))
        return VStack(spacing: gridSpacing) {
            ForEach(rows, id: \.self) { row in
                Color.clear
                    .aspectRatio(row.count == 1 ? size.gridRatio / 1.5 : size.gridRatio, contentMode: .fit)
                    .overlay {
                        HStack(spacing: gridSpacing) {
                            ForEach(row, id: \.self) { index in
                                tile(index, corners: corners(at: index, in: row, isTop: row == rows.first, isBottom: row == rows.last))
                            }
                        }
                    }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var column: some View {
        MediaColumn(aspectRatios: blocks.map(Self.columnRatio)) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, _ in tile(index) }
        }
    }

    private func tile(_ index: Int) -> some View {
        tile(index, corners: .init(all: cornerRadius))
    }

    @ViewBuilder
    private func tile(_ index: Int, corners: RectangleCornerRadii) -> some View {
        let block = blocks[index]
        if let payload = block.media {
            let hidden = placement.layout == .grid && index + 1 == maxShown ? blocks.count - index - 1 : 0
            let label = Self.label(for: payload, at: index, of: blocks.count)
            MediaTile(
                payload: payload, blockId: block.id, corners: corners,
                label: hidden > 0 ? "\(label), \(hidden) more" : label, moreCount: hidden,
                mediaTapHandler: mediaTapHandler,
                onSelect: onSelect.map { select in { select(block.id) } }, isSelected: selected == block.id
            )
        }
    }

    /// Only the outside of the whole grid is rounded.
    private func corners(at index: Int, in row: Range<Int>, isTop: Bool, isBottom: Bool) -> RectangleCornerRadii {
        let isFirst = index == row.lowerBound, isLast = index == row.upperBound - 1
        return RectangleCornerRadii(
            topLeading: isTop && isFirst ? cornerRadius : 0, bottomLeading: isBottom && isFirst ? cornerRadius : 0,
            bottomTrailing: isBottom && isLast ? cornerRadius : 0, topTrailing: isTop && isLast ? cornerRadius : 0
        )
    }

    private var size: MediaBlockSize { Self.size(of: blocks) }

    private static func size(of blocks: [TextBlock]) -> MediaBlockSize {
        guard case .media(_, let size)? = blocks.first?.kind else { return .medium }
        return size
    }

    /// "Photo 2 of 4", and its caption.
    static func label(for payload: MediaPayload, at index: Int, of count: Int) -> String {
        let kind = payload.kind == .video ? "Video" : "Photo"
        let place = count > 1 ? "\(kind) \(index + 1) of \(count)" : kind
        return [place, payload.caption].compactMap(\.self).joined(separator: ", ")
    }

    /// Two in a row. With an odd number the first gets a row to itself.
    static func gridRows(_ count: Int) -> [Range<Int>] {
        let odd = count % 2
        return (odd == 1 ? [0..<1] : []) + stride(from: odd, to: count, by: 2).map { $0..<$0 + 2 }
    }

    // MARK: - Beside text

    /// Room to leave in the text for a `wrap` group.
    static func cutout(for blocks: [TextBlock], placement: MediaPlacement) -> TextCutout {
        TextCutout(
            side: placement.side ?? .right, widthFraction: size(of: blocks).wrapFraction,
            aspectRatio: MediaColumn.aspectRatio(of: blocks.map(columnRatio))
        )
    }

    /// Very tall photos are cut down, or little text would fit next to them.
    private static func columnRatio(_ block: TextBlock) -> CGFloat {
        min(max(block.media?.aspectRatio ?? 1, 0.75), 1.6)
    }
}

private extension MediaBlockSize {
    /// Width divided by height of a row with two photos.
    var gridRatio: CGFloat {
        switch self {
        case .small: 3.8
        case .medium: 2.66
        case .large: 2
        }
    }

    var scrollRatio: CGFloat {
        switch self {
        case .small: 2.66
        case .medium: 2
        case .large: 1.5
        }
    }

    var wrapFraction: CGFloat {
        switch self {
        case .small: 0.34
        case .medium: 0.44
        case .large: 0.54
        }
    }
}
