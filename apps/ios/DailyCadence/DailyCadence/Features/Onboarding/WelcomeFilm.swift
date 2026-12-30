import AVFoundation
import SwiftUI

/// The picture on the sign-in page: a pencil sketch of a small plant that
/// grows into a whole island, then a year going by in fast forward.
///
/// It's a video because half of it is drawn and half is the 3D island, and it
/// starts right away. It plays once and stays on its last frame. The tools
/// that make it are in `design/sign-in-animations/app-video`.
struct WelcomeFilm: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            let size = Self.size(for: space.size.width)
            Group {
                if reduceMotion {
                    Image("WelcomeFilmEnd").resizable()
                } else {
                    FilmPlayer(name: colorScheme == .dark ? "welcome-dark" : "welcome-light", isPlaying: scenePhase != .background)
                        .id(colorScheme)
                }
            }
            .frame(width: size.width, height: size.height)
            .offset(y: Self.offset(for: space.size))
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("A small plant grows into an island with a cottage, and the seasons go by")
        .accessibilityAddTraits(.isImage)
    }

    /// The video is 1206 by 1980. It always fills the width.
    static func size(for width: CGFloat) -> CGSize {
        CGSize(width: width, height: width * 1980 / 1206)
    }

    /// When there isn't room for all of it, the sky goes before the island does.
    static func offset(for space: CGSize) -> CGFloat {
        let shore = size(for: space.width).height * 0.58
        return min(0, space.height - shore)
    }
}

private struct FilmPlayer: UIViewRepresentable {
    let name: String
    let isPlaying: Bool

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        guard let url = Bundle.main.url(forResource: name, withExtension: "mp4") else { return view }
        let player = AVPlayer(url: url)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resize
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        // Playing again at the end does nothing, so it stays on the last frame.
        isPlaying ? view.playerLayer.player?.play() : view.playerLayer.player?.pause()
    }

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
