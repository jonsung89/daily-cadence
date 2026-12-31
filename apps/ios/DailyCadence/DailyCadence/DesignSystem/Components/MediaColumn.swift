import SwiftUI

/// Photos below each other, each as wide as the column. The gaps grow with the
/// width too, so the whole column keeps one shape at any width and text can
/// leave the right room for it.
struct MediaColumn: Layout {
    /// Width divided by height, for each photo.
    let aspectRatios: [CGFloat]

    /// Of the column's width.
    static let gap: CGFloat = 0.05

    static func aspectRatio(of ratios: [CGFloat]) -> CGFloat {
        guard !ratios.isEmpty else { return 1 }
        return 1 / (ratios.reduce(0) { $0 + 1 / $1 } + gap * CGFloat(ratios.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        guard width.isFinite else { return .zero }
        return CGSize(width: width, height: width / Self.aspectRatio(of: aspectRatios))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, ratio) in zip(subviews, aspectRatios) {
            let size = CGSize(width: bounds.width, height: bounds.width / ratio)
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(size))
            y += size.height + bounds.width * Self.gap
        }
    }
}
