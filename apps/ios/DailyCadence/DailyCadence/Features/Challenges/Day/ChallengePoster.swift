import Photos
import SwiftUI

struct ChallengeDayShare: View {
    let challenge: Challenge
    let day: ChallengeDay
    @Environment(\.dismiss) private var dismiss
    @State private var includesPhotos = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !day.photos.isEmpty {
                    Toggle("Include progress photos", isOn: $includesPhotos)
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .padding().background(challenge.color.card, in: .rect(cornerRadius: 20))
                        .padding(.horizontal)
                }
                let photos = day.photosForSharing(include: includesPhotos)
                ChallengePoster(color: challenge.color, photos: photos) { images in
                    VStack(spacing: 18) {
                        Text(challenge.name).font(.DS.serif(size: 21, weight: .bold)).multilineTextAlignment(.center)
                        ChallengeRing(done: day.doneCount(of: challenge), total: challenge.tasks(on: day.day).count,
                                      color: challenge.color, size: 216, line: 19, track: challenge.color.card) {
                            VStack(spacing: 0) {
                                Text("\(challenge.number(of: day.day))")
                                    .font(.DS.serif(size: 80, weight: .bold))
                                    .lineLimit(1).minimumScaleFactor(0.55).frame(width: 142)
                                Text("of \(challenge.length)").font(.DS.serif(size: 22, weight: .medium)).challengeSlant()
                            }
                            .dynamicTypeSize(.large)
                        }
                        if includesPhotos {
                            photoGrid(photos.compactMap { images[$0.id] })
                        }
                        Text("DailyCadence").font(.DS.sans(size: 15, weight: .medium)).foregroundStyle(challenge.color.secondary)
                    }
                }
                .id(includesPhotos)
            }
            .foregroundStyle(challenge.color.ink)
            .background(challenge.color.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .tint(challenge.color.accent)
    }

    private func photoGrid(_ photos: [UIImage]) -> some View {
        let columns = min(max(1, photos.count), 3)
        return VStack(spacing: 3) {
            ForEach(0..<((photos.count + columns - 1) / columns), id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if photos.indices.contains(index) {
                                    Image(uiImage: photos[index]).resizable().scaledToFill()
                                }
                            }
                            .clipped()
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 20))
        .accessibilityHidden(true)
    }
}

/// Load the pictures before rendering. An ImageRenderer doesn't run view tasks.
struct ChallengePoster<Picture: View>: View {
    let color: ChallengeColor
    let photos: [ChallengeDay.Photo]
    var tiles: ChallengeTiles? = nil
    @ViewBuilder let picture: ([UUID: UIImage]) -> Picture

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var images: [UUID: UIImage] = [:]
    @State private var output: UIImage?
    @State private var saved = false
    @State private var saveFailed = false
    @State private var loading = true
    @State private var retry = 0

    private struct Request: Hashable {
        let photos: [ChallengeDay.Photo]
        let retry: Int
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                picture(images).allowsHitTesting(false)
                tiles
            }
            .frame(maxWidth: 580)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 8) {
                if let output {
                    let missing = photos.count - images.count
                    if missing > 0 {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        layout {
                            Text(missing == 1 ? "1 photo couldn’t load." : "\(missing) photos couldn’t load.")
                                .foregroundStyle(color.secondary)
                            Button { retry += 1 } label: {
                                Text("Try again").frame(minHeight: 44)
                            }
                            .disabled(loading)
                        }
                        .font(.DS.small)
                    }
                    actions(output)
                } else if loading {
                    if !photos.isEmpty { ProgressView("Preparing your picture") }
                } else {
                    Text("Couldn’t prepare the picture. Try again.")
                        .multilineTextAlignment(.center)
                    Button("Try again") { retry += 1 }.buttonStyle(.glass).controlSize(.large)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: 580)
        }
        .task(id: Request(photos: photos, retry: retry)) { await prepare() }
        .onChange(of: scheme) { _, _ in if !loading && output != nil { render() } }
        .sensoryFeedback(.success, trigger: saved) { _, isSaved in isSaved }
        .alert("Couldn’t save the picture", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow DailyCadence to add photos in Settings, then try again.")
        }
    }

    private func actions(_ picture: UIImage) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
        let image = Image(uiImage: picture)
        return layout {
            Button { Task { await save(picture) } } label: { Text(saved ? "Saved to Photos" : "Save").frame(maxWidth: .infinity) }
                .buttonStyle(.glass)
                .disabled(saved)
            ShareLink(item: image, preview: SharePreview("DailyCadence", image: image)) {
                Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(color.onAccent)
        }
        .font(.DS.sans(size: 17, weight: .semibold)).controlSize(.large)
    }

    private func save(_ picture: UIImage) async {
        do {
            try await PhotoLibrarySaver.save(picture)
            saved = true
        } catch {
            saveFailed = true
        }
    }

    private func prepare() async {
        loading = true
        var loaded = images
        for photo in photos where loaded[photo.id] == nil {
            guard !Task.isCancelled else { return }
            if let data = await ChallengeStore.shared.imageData(photo, thumbnail: true), let image = UIImage(data: data) {
                let side: CGFloat = photos.count > 12 ? 180 : 600
                loaded[photo.id] = await image.byPreparingThumbnail(ofSize: CGSize(width: side, height: side))
            }
        }
        guard !Task.isCancelled else { return }
        images = loaded
        render()
        loading = false
    }

    private func render() {
        let renderer = ImageRenderer(content: picture(images)
            .foregroundStyle(color.ink)
            .padding(20)
            .frame(width: 390)
            .background(color.background)
            .environment(\.colorScheme, scheme)
            .dynamicTypeSize(.large))
        renderer.scale = 3
        output = renderer.uiImage
        saved = false
    }
}

/// Photos runs the change on its own queue, so this can't belong to the main actor.
nonisolated enum PhotoLibrarySaver {
    static func save(_ picture: UIImage) async throws {
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAsset(from: picture) }
    }

    static func save(video: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: video)
        }
    }
}
