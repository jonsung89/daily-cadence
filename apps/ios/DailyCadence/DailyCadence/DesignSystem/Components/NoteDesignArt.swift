import SwiftUI

/// A design in full color, filling the width from the bottom up.
struct NoteDesignArt: View {
    let design: NoteDesign
    var lift: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            if design.repeats == true {
                // Smaller on small cards, but never blown up on iPad.
                let scale = min(1, max(geometry.size.width, 1) / NoteDesign.pageWidth)
                Image(design.imageName)
                    .resizable(resizingMode: .tile)
                    .frame(width: geometry.size.width / scale, height: geometry.size.height / scale)
                    .scaleEffect(scale, anchor: .topLeading)
            } else {
                Image(design.imageName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: artWidth(in: geometry.size), height: geometry.size.height, alignment: .bottom)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: -lift)
            }
        }
        .background(design.base.color())
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func artWidth(in size: CGSize) -> CGFloat {
        guard let subjectHeight = design.subjectHeight else { return size.width }
        return min(size.width, size.height * 0.72 * NoteDesign.pageWidth / subjectHeight, 520)
    }
}
