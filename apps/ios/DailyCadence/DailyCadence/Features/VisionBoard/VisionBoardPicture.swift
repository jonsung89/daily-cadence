import SwiftUI

/// Keep the page centered and let a close-fitting phone bleed to the edges.
/// The controls follow the keyboard. Only the page moves behind them.
struct BoardViewport<Content: View>: View {
    var writing: CGRect?
    var space: CGRect = .zero
    @ViewBuilder let content: (CGFloat) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let x = proxy.size.width / VisionBoard.width, y = proxy.size.height / VisionBoard.height
            let scale = max(x, y) <= min(x, y) * 1.03 ? max(x, y) : min(x, y)
            // Measure the stationary viewport and the gap between the controls.
            let origin = proxy.frame(in: .global).midY - VisionBoard.height * scale / 2
            let shift = offset(origin: origin, scale: scale)
            content(scale)
                .frame(width: VisionBoard.width, height: VisionBoard.height)
                .scaleEffect(scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18)) { page in
                    page.offset(y: shift)
                }
        }
        .ignoresSafeArea()
    }

    private func offset(origin: CGFloat, scale: CGFloat) -> CGFloat {
        guard let writing, space.height > 0 else { return 0 }
        let top = origin + writing.minY * scale, bottom = origin + writing.maxY * scale
        return max(space.minY - top, min(0, space.maxY - bottom))
    }
}

/// Shows a strip starting at `top` on the 844-point page.
struct VisionBoardPicture: View {
    let board: VisionBoard?
    let facts: VisionBoardFacts
    var top: Double = 0
    var plays = false

    var body: some View {
        GeometryReader { proxy in
            if let board {
                let scale = proxy.size.width / VisionBoard.width
                let area = CGRect(x: 0, y: top, width: VisionBoard.width, height: proxy.size.height / max(0.001, scale))
                BoardPage(board: board, facts: facts, area: area, plays: plays, thumbnail: !plays, scale: scale)
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(y: -top * scale)
            } else {
                invitation
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(board == nil ? "Make a vision board" : "Vision board")
    }

    private var invitation: some View {
        facts.color.background.overlay {
            Image(systemName: "photo.on.rectangle.angled").resizable().scaledToFit()
                .frame(maxWidth: 100, maxHeight: 90)
                .padding(22)
                .foregroundStyle(facts.color.accent)
        }
    }
}

struct BoardPage: View {
    let board: VisionBoard
    let facts: VisionBoardFacts
    var area = CGRect(x: 0, y: 0, width: VisionBoard.width, height: VisionBoard.height)
    var plays = false
    var thumbnail = false
    var scale: CGFloat = 1

    var body: some View {
        let videos = board.items.lazy.filter { $0.photo?.videoSeconds != nil && $0.bounds.intersects(area) }
        let playing = plays ? Set(videos.prefix(3).map(\.id)) : []
        ZStack(alignment: .topLeading) {
            board.paper(facts.color)
            ForEach(board.items) { item in
                if item.bounds.intersects(area) {
                    BoardPiece(item: item, facts: facts, thumbnail: thumbnail, plays: playing.contains(item.id), scale: scale)
                        .scaleEffect(item.scale)
                        .rotationEffect(.degrees(item.rotation))
                        .position(item.center)
                }
            }
        }
        .frame(width: VisionBoard.width, height: VisionBoard.height)
        .dynamicTypeSize(.large)
        .clipped()
    }
}

extension VisionBoard {
    func paper(_ color: ChallengeColor) -> Color { background.map { Color(hex: $0) } ?? color.top }
}

extension VisionBoard.Look {
    func uiFont(_ size: CGFloat) -> UIFont {
        let face: UIFont? = switch self {
        case .serif: FontRepository.shared.font(id: "playfair")?.uiFont(size: size, weight: 700)
        case .italic: UIFont(name: "Baskerville-SemiBoldItalic", size: size)
        case .hand: UIFont(name: "Noteworthy-Bold", size: size)
        case .poster: .systemFont(ofSize: size, weight: .black, width: .condensed)
        case .typed: UIFont(name: "AmericanTypewriter", size: size)
        }
        return face ?? .systemFont(ofSize: size)
    }
}

extension VisionBoard.Words {
    /// Use the same word wrapping for the text view, the board and the still.
    fileprivate var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakStrategy = []
        return [.font: look.uiFont(fontSize), .foregroundColor: UIColor(hex: color), .paragraphStyle: paragraph]
    }

    var size: CGSize {
        let font = look.uiFont(fontSize), copy = text.isEmpty ? "Your words" : text
        let inset: CGFloat = box ? 30 : 0
        let rect = (copy + (copy.hasSuffix("\n") ? " " : "") as NSString)
            .boundingRect(with: CGSize(width: 320 - inset, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
        let width = rect.height > font.lineHeight + 1 && !copy.contains("\n") ? 320 : ceil(rect.width) + 2 + inset
        return CGSize(width: min(320, width), height: ceil(max(font.lineHeight, rect.height)) + (box ? 20 : 0))
    }
}

struct BoardWords: View {
    let words: VisionBoard.Words
    var session: BoardSession?

    var body: some View {
        let size = words.size
        ZStack {
            if session == nil || words.text.isEmpty {
                let text = NSAttributedString(string: words.text.isEmpty ? "Your words" : words.text, attributes: words.attributes)
                Canvas { context, size in
                    context.withCGContext { graphics in
                        UIGraphicsPushContext(graphics)
                        text.draw(with: CGRect(origin: .zero, size: size), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                        UIGraphicsPopContext()
                    }
                }
                .opacity(words.text.isEmpty ? 0.5 : 1)
            }
            if let session { BoardWordField(words: words, text: session.text) }
        }
        .padding(.horizontal, words.box ? 15 : 0).padding(.vertical, words.box ? 10 : 0)
        .frame(width: size.width, height: size.height)
        .background(words.box ? Color(hex: 0xFFF5F5) : .clear, ignoresSafeAreaEdges: [])
        .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
    }
}

private struct BoardWordField: UIViewRepresentable {
    let words: VisionBoard.Words
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textAlignment = .center
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityLabel = "Your words"
        view.delegate = context.coordinator
        DispatchQueue.main.async { [weak view] in view?.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        // Touching the text on every key press confuses autocorrect, and words
        // go missing. Only a new style or a change from outside needs it.
        guard view.markedTextRange == nil else { return }
        var style = words
        style.text = ""
        guard view.text != text || context.coordinator.style != style else { return }
        context.coordinator.style = style
        let attributes = words.attributes, selection = view.selectedRange
        if view.text == text {
            view.textStorage.setAttributes(attributes, range: NSRange(location: 0, length: view.textStorage.length))
        } else {
            view.attributedText = NSAttributedString(string: text, attributes: attributes)
        }
        if NSMaxRange(selection) <= view.textStorage.length { view.selectedRange = selection }
        view.typingAttributes = attributes
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let text: Binding<String>
        var style: VisionBoard.Words?
        init(_ text: Binding<String>) { self.text = text }
        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }
}

struct BoardPiece: View {
    let item: VisionBoard.Item
    let facts: VisionBoardFacts
    var thumbnail = false
    var plays = false
    var still: UIImage?
    var editor = false
    var scale: CGFloat = 1
    @Environment(\.displayScale) private var displayScale

    var body: some View { content.frame(width: item.size.width, height: item.size.height) }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .photo(let photo):
            let pad = item.framed ? min(7, item.size.height * 0.05) : 0
            BoardPhoto(photo: photo, thumbnail: thumbnail, plays: plays, still: still,
                       pixels: item.pixels(at: scale * displayScale), editor: editor)
                .id(photo.id)
                .padding(item.framed ? 0 : -0.25)
                .padding([.horizontal, .top], pad).padding(.bottom, pad * 3)
                .background(item.framed ? Color(hex: 0xFFFAF7) : facts.color.tint, ignoresSafeAreaEdges: [])
                .shadow(color: .black.opacity(item.framed ? 0.2 : 0), radius: 7, y: 4)
        case .words(let words):
            BoardWords(words: words)
        case .sticker(let sticker):
            BoardSticker(sticker: sticker, facts: facts)
        case .stroke(let stroke):
            Path(stroke.path).stroke(Color(hex: stroke.color),
                                     style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
        }
    }
}

extension VisionBoard.Item {
    /// A wide landscape photo filling a tall tile needs enough pixels for its short edge.
    func pixels(at density: CGFloat) -> Int {
        let aspect = min(4, max(0.25, photo?.aspect ?? 1))
        let edge = max(size.width * max(1, 1 / aspect), size.height * max(1, aspect))
        return Int(min(2048, max(1, edge * scale * density)).rounded(.up))
    }
}

private struct BoardPhoto: View {
    let photo: ChallengeDay.Photo
    let thumbnail: Bool
    let plays: Bool
    let still: UIImage?
    let pixels: Int
    let editor: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var loadedPixels = 0
    @State private var url: URL?
    @Environment(\.scenePhase) private var phase
    private let store = VisionBoardStore.shared

    private struct Request: Equatable {
        let photo: ChallengeDay.Photo, user: UUID?
        let pixels: Int, thumbnail: Bool
        let refresh: Int, phase: ScenePhase
    }

    var body: some View {
        #if DEBUG
        let still = self.still ?? VisionBoardExample.image(photo.id)
        #endif
        let request = Request(photo: photo, user: store.userId, pixels: pixels, thumbnail: thumbnail,
                              refresh: store.refresh, phase: phase)
        Color.clear
            .overlay {
                if let image = still ?? image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .overlay {
                if plays, phase == .active, !reduceMotion, let url {
                    InlineVideoPlayer(url: url) { self.url = nil }
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if editor, let seconds = photo.videoSeconds {
                    Label(String(format: "0:%02d", Int(seconds.rounded(.up))), systemImage: "play.fill")
                    .font(.DS.sans(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: Capsule()).padding(6)
                }
            }
            .task(id: request) {
                guard still == nil, phase == .active else { return }
                let target = thumbnail ? min(600, pixels) : pixels
                if image != nil, loadedPixels == target { return }
                var result = await store.image(photo, pixels: target, thumbnail: thumbnail)
                if result == nil, photo.videoSeconds == nil, !Task.isCancelled {
                    result = await store.image(photo, pixels: target, thumbnail: !thumbnail)
                }
                if let result, request.user == store.userId, !Task.isCancelled {
                    image = result
                    loadedPixels = target
                }
            }
            .task(id: plays && !reduceMotion) {
                guard plays, !reduceMotion, photo.videoSeconds != nil else { url = nil; return }
                url = await store.video(photo)
            }
    }
}

struct BoardSticker: View {
    let sticker: VisionBoard.Sticker
    let facts: VisionBoardFacts

    @ViewBuilder var body: some View {
        switch sticker {
        case .day:
            GeometryReader { proxy in
                StickyNote(number: facts.dayNumber, color: facts.color, mark: facts.mark, size: proxy.size.width)
            }
        case .ring:
            ChallengeRing(done: facts.tasksDone, total: max(1, facts.tasks), color: facts.color,
                          size: 100, line: 10) {
                Text("\(facts.tasksDone)").font(.DS.serif(size: 26, weight: .bold)).foregroundStyle(facts.color.ink)
            }
            .padding(6).background(facts.color.card, in: Circle())
        case .heart, .star:
            let symbol = sticker == .heart ? "heart.fill" : "star.fill"
            Image(systemName: symbol).resizable().scaledToFit().foregroundStyle(facts.color.noteMark)
                .padding(7)
                .background {
                    Image(systemName: symbol).resizable().scaledToFit().padding(3).foregroundStyle(Color(hex: 0xFFF8F6))
                }
        case .tape:
            BoardPaper(tape: true).fill(Color(hex: 0xF5ECC6, opacity: 0.85))
        case .torn:
            VStack(spacing: 0) {
                Text(verbatim: facts.name).font(.DS.serif(size: 44, weight: .bold))
                    .lineLimit(2).minimumScaleFactor(0.31)
                Text(verbatim: facts.dates).font(Font(VisionBoard.Look.italic.uiFont(18)))
                    .lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
            }
            .multilineTextAlignment(.center).foregroundStyle(facts.color.noteMark)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BoardPaper(tape: false).fill(Color(hex: 0xFFF5F5)))
        }
    }
}

private struct BoardPaper: Shape {
    let tape: Bool

    func path(in rect: CGRect) -> Path {
        let corners: [(CGFloat, CGFloat)] = tape
            ? [(0,0),(3,20),(0,40),(3,60),(0,80),(3,100),(100,100),(97,80),(100,60),(97,40),(100,20),(97,0)]
            : [(0,4),(8,0),(20,5),(34,1),(50,4),(66,0),(82,5),(100,1),(99,96),(86,100),(70,95),(52,99),(36,96),(20,100),(0,95)]
        var path = Path()
        path.addLines(corners.map { CGPoint(x: $0.0 * rect.width / 100, y: $0.1 * rect.height / 100) })
        path.closeSubpath()
        return path
    }
}
