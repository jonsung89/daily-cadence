import Photos
import SwiftUI

/// The finished board on its own page.
struct VisionBoardScreen: View {
    let challengeId: UUID
    @State private var editing = false
    @State private var deleting = false
    @State private var exporting = false
    @State private var message: String?
    @State private var share: BoardShare?
    @State private var screenSize: CGSize = .zero
    @Environment(\.colorScheme) private var scheme
    private let store = VisionBoardStore.shared

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let facts = ChallengeStore.shared.challenge(challengeId)?.boardFacts ?? VisionBoardFacts()
            ZStack {
                facts.color.background.ignoresSafeArea()
                if let board = store.board(for: challengeId) {
                    BoardViewport { scale in BoardPage(board: board, facts: facts, plays: !editing, scale: scale) }
                        .accessibilityHidden(true)
                    // The board runs under the top bar. VoiceOver needs one that doesn't cover Edit.
                    Color.clear.allowsHitTesting(false)
                        .accessibilityElement().accessibilityLabel("Vision board").accessibilityAddTraits(.isImage)
                    actions(board, facts).frame(maxHeight: .infinity, alignment: .bottom)
                } else if store.loading {
                    ProgressView("Loading your vision board")
                } else {
                    ScrollView {
                        VStack(spacing: 18) {
                            VisionBoardPicture(board: nil, facts: facts)
                                .frame(width: 180, height: 220).clipShape(.rect(cornerRadius: 24))
                                .rotationEffect(.degrees(-5))
                            Text("Your vision board").font(.DS.serif(size: 32, weight: .semibold))
                            Text("Add photos, words and drawings for \(facts.name).").font(.DS.body)
                            Button { editing = true } label: {
                                Text("Make a vision board").foregroundStyle(facts.color.onAccent)
                            }
                            .buttonStyle(.glassProminent).controlSize(.large)
                        }
                        .multilineTextAlignment(.center).foregroundStyle(facts.color.ink)
                        .padding(28).frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .toolbar {
                if let board = store.board(for: challengeId) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("More", systemImage: "ellipsis") {
                            Button("Share", systemImage: "square.and.arrow.up") {
                                use(board, ChallengeStore.shared.challenge(challengeId)?.boardFacts ?? VisionBoardFacts(), for: .share)
                            }
                            Button("Delete vision board", systemImage: "trash", role: .destructive) { deleting = true }
                        }
                        .confirmationDialog("Delete this vision board?", isPresented: $deleting, titleVisibility: .visible) {
                            Button("Delete vision board", role: .destructive) { store.delete(board) }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } }
                }
            }
            .tint(facts.color.accent)
            .fullScreenCover(isPresented: $editing) { VisionBoardEditor(challengeId: challengeId, facts: facts) }
        }
        .background(BoardDisplay { screenSize = $0 })
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { $0 }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }

    private func actions(_ board: VisionBoard, _ facts: VisionBoardFacts) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons(board, facts) }.fixedSize(horizontal: true, vertical: false)
            VStack { buttons(board, facts) }
        }
        .font(.DS.sans(size: 16, weight: .semibold))
        .controlSize(.large).padding(.horizontal, 12).padding(.bottom, 6)
        .disabled(exporting)
        .overlay { if exporting { ProgressView().padding().glassEffect() } }
    }

    @ViewBuilder private func buttons(_ board: VisionBoard, _ facts: VisionBoardFacts) -> some View {
        Button("Save for wallpaper") { use(board, facts, for: .wallpaper) }.buttonStyle(.glass)
        Button { use(board, facts, for: .timeline) } label: {
            Text("Add to Timeline").foregroundStyle(facts.color.onAccent)
        }.buttonStyle(.glassProminent)
    }

    private enum Use { case wallpaper, timeline, share }

    /// Makes a still picture of the board as it looks now, and puts it somewhere.
    private func use(_ board: VisionBoard, _ facts: VisionBoardFacts, for use: Use) {
        guard !exporting else { return }
        exporting = true
        let account = store.userId
        Task {
            defer { exporting = false }
            if use == .wallpaper {
                let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard permission == .authorized || permission == .limited else {
                    message = "Allow DailyCadence to add photos in Settings, then try again."
                    return
                }
            }
            guard let image = await still(board, facts, wallpaper: use == .wallpaper), account == store.userId else {
                message = "Some pictures couldn’t load. Check your connection and try again."
                return
            }
            do {
                switch use {
                case .share:
                    share = BoardShare(image: image)
                case .wallpaper:
                    try await PhotoLibrarySaver.save(image)
                    message = "Saved to Photos. To use it as your wallpaper, open it there and tap Share."
                case .timeline:
                    guard case .payload(let picture) = try await MediaImporter.makePayload(fromCameraImage: image),
                          account == store.userId else { return }
                    TimelineStore.shared.add(MockNote(occurredAt: .now, type: .media, content: .media(picture)))
                    message = "Added to your Timeline."
                }
            } catch {
                message = use == .timeline ? "Couldn’t make the picture. Try again."
                    : "Couldn’t save the picture. Check the space on your device and try again."
            }
        }
    }

    /// Paint in layer order. Only the output bitmap and the current source
    /// picture need to stay in memory between draws.
    private func still(_ board: VisionBoard, _ facts: VisionBoardFacts, wallpaper: Bool) async -> UIImage? {
        let page = CGSize(width: VisionBoard.width, height: VisionBoard.height)
        let size = wallpaper ? screenSize : CGSize(width: page.width * 3, height: page.height * 3)
        guard size.width > 0, size.height > 0,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = min(size.width / page.width, size.height / page.height)
        func draw(_ view: some View) {
            let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height)
                .dynamicTypeSize(.large).environment(\.colorScheme, scheme))
            renderer.render { _, paint in
                context.saveGState()
                paint(context)
                context.restoreGState()
            }
        }
        // Extend the paper into any space left around the page on a wallpaper.
        draw(board.paper(facts.color))
        for item in board.items where item.bounds.intersects(CGRect(origin: .zero, size: page)) {
            var still: UIImage?
            if let photo = item.photo {
                still = await store.image(photo, pixels: item.pixels(at: scale), thumbnail: false)
                guard still != nil else { return nil }
            }
            autoreleasepool {
                draw(BoardPiece(item: item, facts: facts, still: still)
                    .scaleEffect(item.scale).rotationEffect(.degrees(item.rotation)).position(item.center)
                    .frame(width: page.width, height: page.height).clipped().scaleEffect(scale))
            }
        }
        guard let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result)
    }
}

private struct BoardDisplay: UIViewRepresentable {
    let size: (CGSize) -> Void

    func makeUIView(context: Context) -> Reader { Reader() }
    func updateUIView(_ view: Reader, context: Context) { view.size = size }

    final class Reader: UIView {
        var size: ((CGSize) -> Void)?
        override func didMoveToWindow() {
            guard let screen = window?.windowScene?.screen else { return }
            let bounds = screen.nativeBounds
            size?(CGSize(width: min(bounds.width, bounds.height), height: max(bounds.width, bounds.height)))
        }
    }
}

private struct BoardShare: UIViewControllerRepresentable, Identifiable {
    let id = UUID()
    let image: UIImage
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
