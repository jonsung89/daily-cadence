import AVFoundation
import PhotosUI
import SwiftUI

/// Camera and library picks belong to the day the user was looking at,
/// even if the challenge rolls over while the picker is open.
struct AddChallengePhoto: View {
    let challenge: Challenge
    let day: CalendarDay
    @Environment(\.dismiss) private var dismiss
    @State private var camera = false
    @State private var capture: CameraPicker.Capture?
    @State private var item: PhotosPickerItem?
    @State private var trim: MediaImporter.VideoTrimSource?
    @State private var busy = false
    @State private var errorText: String?

    private let limit: Double = 10

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("Add photo or video").font(.DS.serif(size: 28, weight: .bold))
                    Text("Day \(challenge.number(of: day)). Videos can be up to 10 seconds.")
                        .foregroundStyle(challenge.color.secondary)
                    if busy {
                        ProgressView("Adding…")
                    } else {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { openCamera() } label: {
                                Label("Camera", systemImage: "camera").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .foregroundStyle(challenge.color.onAccent)
                        }
                        PhotosPicker(selection: $item, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                            Label("Photo library", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                    if let errorText { Text(errorText).foregroundStyle(challenge.color.secondary) }
                }
                .multilineTextAlignment(.center)
                .controlSize(.large)
                .padding(20)
            }
            .font(.DS.body)
            .foregroundStyle(challenge.color.ink)
            .background(challenge.color.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy)
                }
            }
        }
        .tint(challenge.color.accent)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy)
        .fullScreenCover(isPresented: $camera, onDismiss: importCapture) {
            CameraPicker { result in
                capture = result
                camera = false
            }
            .ignoresSafeArea()
        }
        .onChange(of: item) { _, selection in
            guard let selection else { return }
            item = nil
            process {
                if selection.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    guard let clip = try await selection.loadTransferable(type: VideoFile.self) else {
                        throw MediaImporter.ImportError.loadFailed
                    }
                    try await prepareVideo(clip.url)
                } else {
                    guard let data = try await selection.loadTransferable(type: Data.self) else {
                        throw MediaImporter.ImportError.loadFailed
                    }
                    try await save(.image(data))
                }
            }
        }
        .sheet(item: $trim) { source in
            VideoTrimSheet(source: source, maxDurationSeconds: limit) {
                MediaImporter.discardTrimSource(source)
                trim = nil
            } onConfirm: { range in
                trim = nil
                process { try await export(source, range: range) }
            }
        }
    }

    private func openCamera() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .denied || status == .restricted {
            errorText = "DailyCadence can’t use the camera. Allow camera access in Settings or choose a photo."
        } else {
            camera = true
        }
    }

    private func importCapture() {
        guard let capture else { return }
        self.capture = nil
        process {
            switch capture {
            case .image(let image):
                guard let data = await Task.detached(operation: { image.jpegData(compressionQuality: 0.92) }).value else {
                    throw MediaImporter.ImportError.unsupported
                }
                try await save(.image(data))
            case .video(let url):
                try await prepareVideo(url)
            }
        }
    }

    private func process(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        errorText = nil
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { errorText = "Couldn’t add that photo or video. Try again or choose another one." }
        }
    }

    private func prepareVideo(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let source: MediaImporter.VideoTrimSource
        do {
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds > 0, let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw MediaImporter.ImportError.unsupported
            }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let oriented = size.applying(transform)
            source = .init(sourceURL: url, duration: seconds, aspectRatio: abs(oriented.width) / max(1, abs(oriented.height)),
                           posterData: nil, capturedAt: nil)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        if source.duration > limit {
            trim = source
        } else {
            try await export(source, range: CMTimeRange(start: .zero, duration: CMTime(seconds: source.duration, preferredTimescale: 600)))
        }
    }

    private func export(_ source: MediaImporter.VideoTrimSource, range: CMTimeRange) async throws {
        defer { MediaImporter.discardTrimSource(source) }
        guard range.duration.seconds <= limit else { throw MediaImporter.ImportError.exportFailed }
        let payload = try await MediaImporter.makeTrimmedVideoPayload(source: source, range: range)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = payload.data else { throw MediaImporter.ImportError.exportFailed }
        try data.write(to: url)
        try await save(.video(url))
    }

    private func save(_ source: ChallengeStore.PhotoSource) async throws {
        let store = ChallengeStore.shared
        guard let current = store.challenge(challenge.id), current.canCheck(day, today: store.today(for: current)) else {
            throw MediaImporter.ImportError.loadFailed
        }
        try await store.addPhoto(source, challenge: challenge.id, on: day)
        dismiss()
    }
}
