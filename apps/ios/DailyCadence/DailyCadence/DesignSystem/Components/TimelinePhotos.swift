import SwiftUI

struct TimelinePhotos: View {
    let blocks: [TextBlock]
    let mediaTapHandler: MediaTapHandler?

    var body: some View {
        let photos = blocks.filter { $0.mediaKind == .image }
        if let first = photos.first {
            if photos.count == 1 {
                Color.clear
                    .aspectRatio(1.8, contentMode: .fit)
                    .frame(maxHeight: 220)
                    .frame(maxWidth: .infinity)
                    .overlay { photo(first) }
            } else {
                HStack(spacing: 6) {
                    ForEach(Array(photos.prefix(3).enumerated()), id: \.element.id) { index, block in
                        photo(block, additionalCount: index == 2 ? photos.count - 3 : 0)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func photo(_ block: TextBlock, additionalCount: Int = 0) -> some View {
        if case .media(let payload, _) = block.kind {
            TimelinePhoto(payload: payload, id: block.id, additionalCount: additionalCount,
                          mediaTapHandler: mediaTapHandler)
        }
    }
}

private struct TimelinePhoto: View {
    let payload: MediaPayload
    let id: UUID
    let additionalCount: Int
    let mediaTapHandler: MediaTapHandler?
    @State private var showViewer = false

    var body: some View {
        GeometryReader { geometry in
            Button {
                if let mediaTapHandler {
                    mediaTapHandler.onTap(payload, id)
                } else {
                    showViewer = true
                }
            } label: {
                Color.DS.taupe
                    .overlay {
                        ResolvedMediaPoster(payload: payload)
                    }
                    .clipped()
                    .overlay {
                        if additionalCount > 0 {
                            ZStack {
                                Color.black.opacity(0.55)
                                Text("+\(additionalCount)")
                                    .font(.DS.sans(size: 20, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipShape(.rect(cornerRadius: 8))
                    .contentShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open photo")
            .accessibilityValue(additionalCount > 0 ? "\(additionalCount) more photos in this note" : "")
            .modifier(MatchedGeometryModifier(handler: mediaTapHandler, id: id))
        }
        .fullScreenCover(isPresented: $showViewer) {
            MediaViewerScreen(media: payload)
        }
    }
}
