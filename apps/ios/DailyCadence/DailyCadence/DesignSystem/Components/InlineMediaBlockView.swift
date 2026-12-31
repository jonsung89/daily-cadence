import SwiftUI

/// A photo or video on its own line, as wide as its size says and in its own
/// shape. Small and medium ones are centered.
struct InlineMediaBlockView: View {
    let payload: MediaPayload
    let size: MediaBlockSize
    var cornerRadius: CGFloat = 8
    var mediaTapHandler: MediaTapHandler?
    var blockId: UUID?
    var label: String?
    var onSelect: (() -> Void)?
    var isSelected = false

    var body: some View {
        // The space gets its height from its width alone, so what's inside
        // can't change it.
        Color.clear
            .aspectRatio(payload.aspectRatio / size.widthFraction, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    MediaTile(
                        payload: payload, blockId: blockId, corners: .init(all: cornerRadius), label: label,
                        mediaTapHandler: mediaTapHandler, onSelect: onSelect, isSelected: isSelected
                    )
                    .frame(width: geometry.size.width * size.widthFraction)
                    .frame(maxWidth: .infinity)
                }
            }
    }
}
