import SwiftUI

/// A card's text flowing round a photo, which `Text` can't do.
struct WrappedRichText: UIViewRepresentable {
    let text: RichText
    let styler: RichTextStyler
    let cutout: TextCutout
    let onToggle: ((Int) -> Void)?

    @Environment(\.lineLimit) private var lineLimit

    func makeUIView(context: Context) -> Canvas { Canvas() }

    func updateUIView(_ view: Canvas, context: Context) {
        view.tintColor = UIColor(Color.DS.sageDeep)
        view.cutout = cutout
        view.onToggle = onToggle
        view.textView.styler = styler
        view.show(text)
        view.textView.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textView.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        view.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Canvas, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.height(for: width))
    }

    final class Canvas: RichTextCanvas {
        private var shown: RichText?

        init() {
            super.init(textView: StyledTextView(frame: .zero, textContainer: nil))
            textView.isEditable = false
        }

        required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

        func show(_ text: RichText) {
            guard text != shown else { return }
            shown = text
            textView.load(text)
        }

        /// Only links and checkboxes take taps. The rest belong to the card.
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            checkbox(at: point) || isLink(at: point)
        }

        private func isLink(at point: CGPoint) -> Bool {
            guard bounds.contains(point), let range = textView.characterRange(at: point) else { return false }
            let offset = textView.offset(from: textView.beginningOfDocument, to: range.start)
            return textView.look(at: offset).link != nil
                && textView.selectionRects(for: range).contains { $0.rect.insetBy(dx: -8, dy: -8).contains(point) }
        }
    }
}
