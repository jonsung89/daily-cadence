import UIKit

/// A text view with what belongs beside its lines: bullets, numbers,
/// checkboxes and prompts. They're not part of the text, and not inside the
/// text view, where VoiceOver couldn't reach the checkboxes.
class RichTextCanvas: UIView {
    let textView: StyledTextView
    var cutout: TextCutout? { didSet { if cutout != oldValue { setNeedsLayout() } } }
    var onToggle: ((Int) -> Void)?

    private var markers: [Int: UIView] = [:]
    private var prompts: [Int: UILabel] = [:]

    init(textView: StyledTextView) {
        self.textView = textView
        super.init(frame: .zero)
        textView.setUp()
        addSubview(textView)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

    /// Gray words for a line with nothing in it.
    func prompt(forLine index: Int) -> String? { nil }

    // MARK: - Size

    func height(for width: CGFloat) -> CGFloat {
        makeRoom(in: width)
        var height = textView.height(for: width)
        if textView.textStorage.length == 0, let prompt = prompt(forLine: 0) {
            let line = textView.lines[0]
            let room = width - inset(line)
            let label = promptLabel(prompt, line: line, in: UILabel())
            height = max(height, label.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude)).height)
        }
        return ceil(max(height, cutoutSize(in: width)?.height ?? 0))
    }

    private func cutoutSize(in width: CGFloat) -> CGSize? {
        guard let cutout, cutout.aspectRatio > 0 else { return nil }
        return CGSize(width: width * cutout.widthFraction, height: width * cutout.widthFraction / cutout.aspectRatio)
    }

    private func makeRoom(in width: CGFloat) {
        var paths: [UIBezierPath] = []
        if let cutout, let size = cutoutSize(in: width) {
            let room = CGSize(width: size.width + cutout.spacing, height: size.height + 6)
            paths = [UIBezierPath(rect: CGRect(origin: CGPoint(x: cutout.side == .left ? 0 : width - room.width, y: 0), size: room))]
        }
        let container = textView.textContainer
        if paths.map(\.bounds) != container.exclusionPaths.map(\.bounds) { container.exclusionPaths = paths }
    }

    private func inset(_ line: RichText.Line) -> CGFloat {
        textView.styler.indent(line) + textView.styler.gutter(line)
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        makeRoom(in: bounds.width)
        if textView.frame != bounds { textView.frame = bounds }
        placeMarkers()
    }

    private func placeMarkers() {
        var (oldMarkers, oldPrompts) = (markers, prompts)
        markers = [:]
        prompts = [:]
        let numbers = RichText.numbers(for: textView.lines)
        for (index, line) in textView.lines.enumerated() {
            let range = textView.lineRanges[index]
            let prompt = range.length == 0 ? prompt(forLine: index) : nil
            guard line.kind.isList || prompt != nil,
                  let start = textView.position(from: textView.beginningOfDocument, offset: range.location) else { continue }
            let caret = textView.caretRect(for: start)
            let isRightToLeft = textView.words(inLine: index).startsRightToLeft
            // Lines past the line limit aren't laid out, so they start nowhere.
            guard caret.midY.isFinite, caret.midY < bounds.height, isRightToLeft || caret.minX + 2 >= inset(line) else { continue }
            if line.kind.isList {
                let marker = marker(for: line, number: numbers[index], reusing: oldMarkers.removeValue(forKey: index))
                place(marker, line: line, caret: caret, isRightToLeft: isRightToLeft)
                if let box = marker as? CheckboxControl { setUp(box, index: index, prompt: prompt) }
                markers[index] = marker
            }
            if let prompt {
                let old = oldPrompts.removeValue(forKey: index)
                let label = promptLabel(prompt, line: line, in: old ?? UILabel())
                if old == nil { insertSubview(label, belowSubview: textView) }
                let room = max(0, isRightToLeft ? caret.maxX : bounds.width - caret.minX - besideCutout(at: caret.midY))
                let size = label.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude))
                let width = min(size.width, room)
                label.frame = CGRect(x: isRightToLeft ? caret.maxX - width : caret.minX,
                                     y: caret.midY - label.font.lineHeight / 2, width: width, height: size.height)
                prompts[index] = label
            }
        }
        oldMarkers.values.forEach { $0.removeFromSuperview() }
        oldPrompts.values.forEach { $0.removeFromSuperview() }
    }

    private func besideCutout(at y: CGFloat) -> CGFloat {
        guard let cutout, cutout.side == .right, let size = cutoutSize(in: bounds.width), y < size.height else { return 0 }
        return size.width + cutout.spacing
    }

    private func marker(for line: RichText.Line, number: Int?, reusing old: UIView?) -> UIView {
        let styler = textView.styler
        if line.kind == .check {
            let box = old as? CheckboxControl ?? CheckboxControl()
            if box !== old { old?.removeFromSuperview(); addSubview(box) }
            box.boxSize = styler.boxSize
            box.edge = styler.secondary
            box.isChecked = line.isChecked
            return box
        }
        let label = old as? UILabel ?? UILabel()
        if label !== old { old?.removeFromSuperview(); addSubview(label) }
        label.isAccessibilityElement = false
        label.text = number.map { "\($0)." } ?? "•"
        label.font = styler.font(.init(isBold: true))
        label.textColor = styler.ink
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        return label
    }

    private func place(_ marker: UIView, line: RichText.Line, caret: CGRect, isRightToLeft: Bool) {
        let gutter = textView.styler.gutter(line)
        let start = isRightToLeft ? caret.maxX : caret.minX - gutter
        if let box = marker as? CheckboxControl {
            // At least 44 points to tap, a little of it outside the text's edge.
            let width = max(44, box.boxSize)
            let outside = min(6, width - box.boxSize)
            let height = max(textView.styler.isCompact ? textView.styler.rowHeight : 44, box.boxSize)
            box.boxInset = isRightToLeft ? width - outside - box.boxSize : outside
            box.frame = CGRect(x: isRightToLeft ? start + gutter + outside - width : start - outside,
                               y: caret.midY - height / 2, width: width, height: height)
        } else {
            let edge = textView.styler.isCompact ? 0 : 5 * textView.styler.scale
            let size = marker.sizeThatFits(.zero)
            let width = min(size.width, gutter - edge - 2)
            marker.frame = CGRect(x: isRightToLeft ? start + gutter - edge - width : start + edge,
                                  y: caret.midY - size.height / 2, width: width, height: size.height)
        }
    }

    private func setUp(_ box: CheckboxControl, index: Int, prompt: String?) {
        box.isUserInteractionEnabled = onToggle != nil
        box.onTap = { [weak self] in self?.onToggle?(index) }
        let words = textView.words(inLine: index)
        box.accessibilityLabel = words.isEmpty ? prompt ?? "Empty item" : words
    }

    private func promptLabel(_ prompt: String, line: RichText.Line, in label: UILabel) -> UILabel {
        label.isAccessibilityElement = false
        label.numberOfLines = 0
        label.text = prompt
        label.font = textView.styler.font(line: line)
        label.textColor = textView.styler.secondary
        return label
    }

    /// Checkboxes reach a little past the edge.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) || checkbox(at: point)
    }

    func checkbox(at point: CGPoint) -> Bool {
        markers.values.contains { $0 is CheckboxControl && $0.isUserInteractionEnabled && $0.frame.contains(point) }
    }
}
