import SwiftUI

/// One photo or video, filling the space it's given.
///
/// On a card a tap opens a photo full screen. A video plays in place without
/// sound first, and a second tap opens it. In the editor (`onSelect`) a tap
/// picks it.
struct MediaTile: View {
    let payload: MediaPayload
    var blockId: UUID?
    var corners = RectangleCornerRadii()
    var label: String?
    /// How many more there are that aren't shown.
    var moreCount = 0
    /// Opens it with a zoom from its place on the card. Without one the viewer
    /// slides up.
    var mediaTapHandler: MediaTapHandler?
    var onSelect: (() -> Void)?
    var isSelected = false

    @State private var isViewerPresented = false
    @State private var isPlaying = false
    @State private var videoURL: URL?
    @State private var isTempVideo = false

    var body: some View {
        let shape = UnevenRoundedRectangle(cornerRadii: corners, style: .continuous)
        MediaPoster(payload: payload)
            .overlay {
                if payload.kind == .video { video }
            }
            .overlay {
                if moreCount > 0 {
                    Color.black.opacity(0.45)
                    Text("+\(moreCount)")
                        .font(.DS.sans(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.DS.border1, lineWidth: 0.5) }
            .overlay {
                if isSelected {
                    shape.strokeBorder(Color.DS.sageDeep, lineWidth: 3.5)
                    // Stands out on photos close to the ring's color.
                    shape.inset(by: 3.5).strokeBorder(Color.DS.bg2, lineWidth: 1.5)
                }
            }
            .contentShape(shape)
            .onTapGesture(perform: tap)
            .onDisappear(perform: stopVideo)
            .modifier(MatchedGeometryModifier(handler: mediaTapHandler, id: blockId ?? UUID()))
            .fullScreenCover(isPresented: $isViewerPresented) { MediaViewerScreen(media: payload) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label ?? (payload.kind == .video ? "Video" : "Photo"))
            .accessibilityHint(hint)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { tap() }
    }

    private var hint: String {
        if onSelect != nil { return "Shows its options" }
        return payload.kind == .video ? "Plays the video" : "Opens the photo"
    }

    @ViewBuilder
    private var video: some View {
        if isPlaying, let videoURL {
            InlineVideoPlayer(url: videoURL, onEnded: stopVideo)
        } else {
            Image(systemName: "play.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .offset(x: 1)
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: .circle)
        }
    }

    private func tap() {
        if let onSelect { return onSelect() }
        if payload.kind == .video, !isPlaying { return playVideo() }
        // Two players shouldn't run on the same file.
        stopVideo()
        if let mediaTapHandler, let blockId {
            mediaTapHandler.onTap(payload, blockId)
        } else {
            isViewerPresented = true
        }
    }

    private func playVideo() {
        Task {
            guard let resolved = await InlineVideoPlayer.resolveURL(for: payload) else { return }
            videoURL = resolved.url
            isTempVideo = resolved.isTempFile
            isPlaying = true
        }
    }

    private func stopVideo() {
        if isTempVideo, let videoURL { try? FileManager.default.removeItem(at: videoURL) }
        videoURL = nil
        isTempVideo = false
        isPlaying = false
    }
}

extension RectangleCornerRadii {
    init(all radius: CGFloat) {
        self.init(topLeading: radius, bottomLeading: radius, bottomTrailing: radius, topTrailing: radius)
    }
}
