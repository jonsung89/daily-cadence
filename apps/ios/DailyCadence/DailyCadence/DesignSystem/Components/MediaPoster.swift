import SwiftUI

/// The picture of a photo or video, filling the space it's given.
///
/// It's a view of its own with only the payload in it so SwiftUI can skip it
/// when a note is redrawn. Making the image again on every letter typed would
/// be slow.
struct MediaPoster: View {
    let payload: MediaPayload

    var body: some View {
        Color.DS.bg2.overlay {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if payload.ref != nil || payload.posterRef != nil || payload.thumbnailRef != nil {
                ResolvedMediaPoster(payload: payload)
            }
        }
        .clipped()
    }

    /// From the bytes at hand, for a photo that was just added. The small copy
    /// is enough here.
    private var image: UIImage? {
        switch payload.kind {
        case .image: payload.thumbnailData.flatMap(UIImage.init) ?? payload.data.flatMap(UIImage.init)
        case .video: payload.posterData.flatMap(UIImage.init)
        }
    }
}
