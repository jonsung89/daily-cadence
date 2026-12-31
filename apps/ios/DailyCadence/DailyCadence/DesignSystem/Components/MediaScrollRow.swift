import SwiftUI

/// Photos of the same height in a row that scrolls sideways. The next one
/// always shows a little.
struct MediaScrollRow<Tile: View>: View {
    let blocks: [TextBlock]
    /// The row's width divided by its height.
    let heightRatio: CGFloat
    let bleed: CGFloat
    @ViewBuilder let tile: (Int) -> Tile

    private static var spacing: CGFloat { 8 }

    var body: some View {
        // The space gets its height from its width alone, so what's inside
        // can't change it.
        Color.clear
            .aspectRatio(heightRatio, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    let widths = Self.widths(for: blocks.map { $0.media?.aspectRatio ?? 1 }, in: geometry.size)
                    ScrollView(.horizontal) {
                        HStack(spacing: Self.spacing) {
                            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, _ in
                                tile(index).frame(width: widths[index], height: geometry.size.height)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .contentMargins(.horizontal, bleed, for: .scrollContent)
                    .frame(width: geometry.size.width + bleed * 2)
                    .offset(x: -bleed)
                }
            }
    }

    /// Each in its own shape, but never so wide that it hides the next one.
    /// A few narrow ones are widened to fill the row.
    static func widths(for ratios: [CGFloat], in size: CGSize) -> [CGFloat] {
        guard ratios.count > 1 else { return ratios.map { _ in size.width } }
        let widths = ratios.map { min(max($0 * size.height, size.width * 0.3), size.width * 0.82) }
        let room = size.width - spacing * CGFloat(ratios.count - 1)
        let total = widths.reduce(0, +)
        return total < room ? widths.map { $0 * room / total } : widths
    }
}
