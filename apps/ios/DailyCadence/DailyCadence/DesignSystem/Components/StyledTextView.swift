import UIKit

/// Shows a `RichText`. The words and their looks live in the text storage; the
/// kinds of line beside it, since an empty last line has no characters to
/// carry one.
class StyledTextView: UITextView, NSTextStorageDelegate {
    var styler = RichTextStyler() {
        didSet { if styler != oldValue { restyleAll() } }
    }
    private(set) var lines = [RichText.Line()]
    /// One per line, without the line break.
    private(set) var lineRanges = [NSRange(location: 0, length: 0)]
    /// Text that may not have its final look yet.
    private(set) var unsettled: NSRange?
    /// The lines come with the text, so they're not worked out from the edit.
    private var isLoading = false

    func setUp() {
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        // The styler scales fonts itself.
        adjustsFontForContentSizeCategory = false
        linkTextAttributes = [:]
        textStorage.delegate = self
    }

    // MARK: - Text

    var richText: RichText {
        var words = textStorage.string
        words.makeContiguousUTF8()
        var runs: [RichText.Run] = []
        textStorage.enumerateAttribute(.noteLook, in: everything) { value, range, _ in
            guard let look = value as? RichText.Look, look != .plain else { return }
            runs.append(.init(start: range.location, length: range.length, look: look))
        }
        return RichText(words, lines: lines, runs: runs)
    }

    var everything: NSRange { NSRange(location: 0, length: textStorage.length) }

    /// Changes only what's different. Returns where the change in the words
    /// ends, or `nil` when they stay the same.
    @discardableResult
    func load(_ new: RichText) -> Int? {
        let (old, words) = (textStorage.string as NSString, new.text as NSString)
        let changed = old.isEqual(to: new.text) ? nil : Self.difference(old, words)
        isLoading = true
        textStorage.beginEditing()
        if let changed {
            textStorage.replaceCharacters(in: changed.old, with: words.substring(with: changed.new))
        }
        for stretch in new.stretches { textStorage.addAttribute(.noteLook, value: stretch.look, range: stretch.range) }
        // Ending the edit can ask where the cursor is, which needs both.
        lines = new.lines
        textStorage.endEditing()
        isLoading = false
        restyleAll()
        return changed?.new.upperBound
    }

    private static func difference(_ a: NSString, _ b: NSString) -> (old: NSRange, new: NSRange) {
        let shortest = min(a.length, b.length)
        var start = 0
        while start < shortest, a.character(at: start) == b.character(at: start) { start += 1 }
        var end = 0
        while end < shortest - start, a.character(at: a.length - 1 - end) == b.character(at: b.length - 1 - end) { end += 1 }
        // Half an emoji can't be replaced on its own.
        if start > 0, UTF16.isLeadSurrogate(a.character(at: start - 1)) { start -= 1 }
        if end > 0, UTF16.isTrailSurrogate(a.character(at: a.length - end)) { end -= 1 }
        return (NSRange(location: start, length: a.length - end - start), NSRange(location: start, length: b.length - end - start))
    }

    func look(at index: Int) -> RichText.Look {
        guard index >= 0, index < textStorage.length else { return .plain }
        return textStorage.attribute(.noteLook, at: index, effectiveRange: nil) as? RichText.Look ?? .plain
    }

    func looks(in range: NSRange) -> [RichText.Run] {
        var found: [RichText.Run] = []
        textStorage.enumerateAttribute(.noteLook, in: range) { value, range, _ in
            found.append(.init(start: range.location, length: range.length, look: value as? RichText.Look ?? .plain))
        }
        return found
    }

    func setLooks(in range: NSRange, _ change: (inout RichText.Look) -> Void) {
        for var run in looks(in: range) {
            change(&run.look)
            textStorage.addAttribute(.noteLook, value: run.look, range: run.range)
        }
        markUnsettled(range)
    }

    // MARK: - Lines

    func lineIndex(at offset: Int) -> Int {
        var (low, high) = (0, lineRanges.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if lineRanges[middle].location <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }

    func lineIndexes(in range: NSRange) -> ClosedRange<Int> {
        let first = lineIndex(at: range.location)
        // A selection up to the start of a line doesn't include that line.
        let last = lineIndex(at: range.length > 0 ? range.upperBound - 1 : range.location)
        return first...max(first, last)
    }

    func words(inLine index: Int) -> String {
        (textStorage.string as NSString).substring(with: lineRanges[index])
    }

    func setLine(_ index: Int, to line: RichText.Line) {
        guard lines.indices.contains(index), lines[index] != line else { return }
        lines[index] = line
        markUnsettled(lineRanges[index])
    }

    // MARK: - Size

    /// Where the last line is when there's nothing in it. TextKit lays that line
    /// out like the one the cursor is on, so its place is worked out here.
    private var emptyLastLine: CGRect? {
        guard let line = lines.last, lineRanges.last?.length == 0 else { return nil }
        var top: CGFloat = 0
        if lines.count > 1 {
            guard let bottom = bottom(ofLine: lines.count - 2) else { return nil }
            top = bottom + styler.spacing(lines[lines.count - 2]).below + styler.spacing(line).above
        }
        let beside = textContainer.exclusionPaths.map(\.bounds).first { $0.minX <= 0 && top < $0.maxY }?.maxX ?? 0
        return CGRect(x: beside + styler.indent(line) + styler.gutter(line), y: top, width: 0,
                      height: styler.font(typingLook, line: line).lineHeight + styler.leading(line))
    }

    /// For the height of an empty last line.
    var typingLook: RichText.Look { typingAttributes[.noteLook] as? RichText.Look ?? .plain }

    private func bottom(ofLine index: Int) -> CGFloat? {
        guard let layout = textLayoutManager,
              let start = layout.location(layout.documentRange.location, offsetBy: lineRanges[index].location),
              let fragment = layout.textLayoutFragment(for: start) else { return nil }
        // Leaves out TextKit's own idea of an empty last line.
        let last = fragment.textLineFragments.last { $0.characterRange.length > 0 }
        return last.map { fragment.layoutFragmentFrame.minY + $0.typographicBounds.maxY }
    }

    func height(for width: CGFloat) -> CGFloat {
        if textContainer.maximumNumberOfLines > 0 {
            return sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        }
        // Much quicker than `sizeThatFits`, which lays out the whole note again.
        if frame.width != width { frame.size.width = width }
        if let layout = textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
        let bottom = emptyLastLine?.maxY ?? bottom(ofLine: lines.count - 1) ?? 0
        return bottom + styler.spacing(lines[lines.count - 1]).below
    }

    override func caretRect(for position: UITextPosition) -> CGRect {
        guard offset(from: position, to: endOfDocument) == 0, let line = emptyLastLine else {
            return super.caretRect(for: position)
        }
        return CGRect(x: max(0, line.minX - 1), y: line.minY - 1, width: 2, height: line.height + 2)
    }

    // MARK: - Keeping up with edits

    func textStorage(
        _ storage: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions,
        range: NSRange, changeInLength delta: Int
    ) {
        guard mask.contains(.editedCharacters) else { return }
        let words = storage.string as NSString
        if !isLoading {
            let old = NSRange(location: range.location, length: range.length - delta)
            let breaks = Self.ranges(in: words.substring(with: range) as NSString).count - 1
            lines = RichText.lines(lines, at: lineRanges, replacing: old, withBreaks: breaks)
        }
        lineRanges = Self.ranges(in: words)
        if let before = unsettled, before.location > range.location {
            unsettled = NSRange(location: max(range.location, before.location + delta), length: before.length)
        }
        markUnsettled(range)
    }

    private static func ranges(in words: NSString) -> [NSRange] {
        var result: [NSRange] = []
        var start = 0
        while true {
            let next = words.range(of: "\n", options: .literal, range: NSRange(location: start, length: words.length - start))
            guard next.location != NSNotFound else { break }
            result.append(NSRange(location: start, length: next.location - start))
            start = next.upperBound
        }
        result.append(NSRange(location: start, length: words.length - start))
        return result
    }

    private func markUnsettled(_ range: NSRange) {
        unsettled = unsettled.map { NSUnionRange($0, range) } ?? range
    }

    func restyleAll() {
        unsettled = everything
        settle()
    }

    /// Gives changed paragraphs their look. Waits while text is being composed,
    /// as in Japanese: touching it then would break the composition.
    func settle() {
        guard markedTextRange == nil, let range = unsettled else { return }
        unsettled = nil
        var changes: [(NSRange, [NSAttributedString.Key: Any])] = []
        for index in lineIndex(at: range.location)...lineIndex(at: range.upperBound) {
            var paragraph = lineRanges[index]
            if paragraph.upperBound < textStorage.length { paragraph.length += 1 }
            guard paragraph.length > 0 else { continue }
            let isRightToLeft = words(inLine: index).startsRightToLeft
            textStorage.enumerateAttributes(in: paragraph) { found, range, _ in
                var found = found
                // Set by the system when another font stands in, as for emoji.
                if let original = found.removeValue(forKey: Self.originalFont) { found[.font] = original }
                let wanted = styler.attributes(found[.noteLook] as? RichText.Look ?? .plain, line: lines[index], isRightToLeft: isRightToLeft)
                if !(found as NSDictionary).isEqual(to: wanted) { changes.append((range, wanted)) }
            }
        }
        guard !changes.isEmpty else { return }
        textStorage.beginEditing()
        for (range, attributes) in changes { textStorage.setAttributes(attributes, range: range) }
        textStorage.endEditing()
    }

    private static let originalFont = NSAttributedString.Key("NSOriginalFont")
}

extension RichText.Line {
    /// The line Return starts after this one.
    var next: Self {
        switch kind {
        case .title, .heading, .subheading: Self()
        case .body, .bullet, .number, .check: Self(kind: kind, indent: indent)
        }
    }

    var isHeading: Bool { kind == .title || kind == .heading || kind == .subheading }
}

extension RichText {
    /// The kinds of line after an edit that put `breaks` line breaks in place
    /// of `old`.
    static func lines(_ lines: [Line], at ranges: [NSRange], replacing old: NSRange, withBreaks breaks: Int) -> [Line] {
        let first = ranges.lastIndex { $0.location <= old.location } ?? 0
        let last = ranges.lastIndex { $0.location <= old.upperBound } ?? first
        let isAtStart = old.location == ranges[first].location
        let hasRest = old.upperBound < ranges[last].upperBound
        let next = lines[first].next
        var new = [lines[first]] + Array(repeating: next, count: breaks)
        if hasRest {
            if last > first {
                if breaks > 0 || isAtStart { new[breaks] = lines[last] }
            } else if breaks > 0, isAtStart {
                // Return at the start of a line moves the line down.
                new = Array(repeating: next, count: breaks) + [lines[first]]
            } else if breaks > 0, lines[first].isHeading {
                new[breaks] = lines[first]
            }
        }
        return Array(lines[..<first]) + new + Array(lines[(last + 1)...])
    }
}
