import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Import in selection order, with just one full asset in memory. Resume
/// the queue after the trim sheet closes, including when a clip is skipped.
struct BoardImport: ViewModifier {
    @Bindable var session: BoardSession
    @State private var selection: [PhotosPickerItem] = []
    @State private var queue: [PhotosPickerItem] = []
    @State private var source: MediaImporter.VideoTrimSource?
    @State private var confirmed: (MediaImporter.VideoTrimSource, CMTimeRange)?
    @State private var pass = 0
    @State private var failed = false
    @State private var showingError = false
    @State private var first = true

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $session.picking, selection: $selection, maxSelectionCount: 30, selectionBehavior: .ordered,
                          matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .onChange(of: selection) { _, items in
                guard !items.isEmpty else { return }
                (queue, selection) = (items, [])
                (session.busy, first) = (true, true)
                pass += 1
            }
            .sheet(item: $source, onDismiss: { pass += 1 }) { clip in
                VideoTrimSheet(source: clip, maxDurationSeconds: 10) {
                    MediaImporter.discardTrimSource(clip)
                    source = nil
                } onConfirm: { range in
                    confirmed = (clip, range)
                    source = nil
                }
            }
            .task(id: session.busy ? pass : 0) {
                if session.busy { await next() } else { queue = []; failed = false }
            }
            .onDisappear {
                if let source { MediaImporter.discardTrimSource(source) }
            }
            .alert("Some photos or videos couldn’t be added. Check that they’re on this device and try again.",
                   isPresented: $showingError) { Button("OK") {} }
    }

    private func next() async {
        if let (clip, range) = confirmed {
            confirmed = nil
            do { try await importVideo(clip, range) } catch { if !Task.isCancelled { failed = true } }
        }
        while session.busy && !queue.isEmpty && !Task.isCancelled {
            let item = queue.removeFirst()
            do {
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    let clip = try await Self.clip(item)
                    if !session.busy || Task.isCancelled { MediaImporter.discardTrimSource(clip); return }
                    if clip.duration > 10 { source = clip; return }
                    let duration = CMTime(seconds: clip.duration, preferredTimescale: 600)
                    try await importVideo(clip, CMTimeRange(start: .zero, duration: duration))
                } else {
                    switch try await MediaImporter.makePayload(from: item) {
                    case .payload(let payload): try add(payload, seconds: nil)
                    case .needsTrim(let clip): source = clip; return
                    }
                }
            } catch { if !Task.isCancelled { failed = true } }
        }
        guard !Task.isCancelled, session.busy else { return }
        (session.busy, showingError, failed) = (false, failed, false)
    }

    private func add(_ payload: MediaPayload, seconds: Double?) throws {
        guard session.busy, !Task.isCancelled, session.owner == VisionBoardStore.shared.userId else { throw CancellationError() }
        let photo = try VisionBoardStore.shared.keep(payload, seconds: seconds, for: session.board.id)
        session.add(photo, first: first)
        first = false
    }

    private func importVideo(_ clip: MediaImporter.VideoTrimSource, _ range: CMTimeRange) async throws {
        let duration = CMTimeMinimum(range.duration, CMTime(seconds: 10, preferredTimescale: 600))
        let window = CMTimeRange(start: range.start, duration: duration)
        let payload = try await MediaImporter.makeTrimmedVideoPayload(source: clip, range: window)
        try add(payload, seconds: duration.seconds)
    }

    /// Check the original before exporting. The note importer otherwise
    /// converts clips up to a minute long without offering the trim sheet.
    private static func clip(_ item: PhotosPickerItem) async throws -> MediaImporter.VideoTrimSource {
        guard let file = try await item.loadTransferable(type: VideoFile.self) else { throw MediaImporter.ImportError.loadFailed }
        do {
            let asset = AVURLAsset(url: file.url)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw MediaImporter.ImportError.unsupported
            }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let oriented = size.applying(transform)
            return .init(sourceURL: file.url, duration: duration, aspectRatio: abs(oriented.width) / max(1, abs(oriented.height)),
                         posterData: nil, capturedAt: nil)
        } catch {
            try? FileManager.default.removeItem(at: file.url)
            throw error
        }
    }
}
