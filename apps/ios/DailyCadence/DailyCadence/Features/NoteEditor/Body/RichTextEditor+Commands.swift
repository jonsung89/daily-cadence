import UIKit

/// What the toolbar and its panels can do to the text.
extension RichTextEditor {
    typealias SelectionState = (position: NoteDraftStore.Position, look: RichText.Look, line: RichText.Line, words: String)

    var selectionState: SelectionState {
        let selection = textView.selectedRange
        return (
            NoteDraftStore.Position(block: id, offset: selection.location),
            selection.length > 0 ? commonLook(in: selection) : typingLook,
            textView.lines[textView.lineIndex(at: selection.location)],
            words(in: selection)
        )
    }

    private func words(in range: NSRange) -> String {
        (textView.textStorage.string as NSString).substring(with: range)
    }

    /// What all the selected words share.
    private func commonLook(in range: NSRange) -> RichText.Look {
        let looks = textView.looks(in: range).map(\.look)
        guard let first = looks.first else { return .plain }
        return looks.dropFirst().reduce(into: first) { common, look in
            common.isBold = common.isBold && look.isBold
            common.isItalic = common.isItalic && look.isItalic
            common.isUnderlined = common.isUnderlined && look.isUnderlined
            common.isStruck = common.isStruck && look.isStruck
            if common.fontId != look.fontId { common.fontId = nil }
            if common.size != look.size { common.size = nil }
            if common.colorId != look.colorId { common.colorId = nil }
            if common.highlightId != look.highlightId { common.highlightId = nil }
            if common.link != look.link { common.link = nil }
        }
    }

    // MARK: - Look

    func toggle(_ style: WritableKeyPath<RichText.Look, Bool>) {
        let isOn = selectionState.look[keyPath: style]
        changeLook { $0[keyPath: style] = !isOn }
    }

    func changeLook(_ change: (inout RichText.Look) -> Void) {
        finishComposing()
        let selection = textView.selectedRange
        guard selection.length > 0 else {
            change(&typingLook)
            applyTypingLook()
            controller.update(from: self)
            return
        }
        edit { textView.setLooks(in: selection, change) }
        refreshTypingLook()
    }

    // MARK: - Lines

    func setLine(_ kind: RichText.Line.Kind) {
        let selected = textView.lineIndexes(in: textView.selectedRange)
        let isUndoing = kind.isList && selected.allSatisfy { textView.lines[$0].kind == kind }
        changeLines { line in
            if isUndoing {
                line = .init()
            } else if line.kind != kind {
                line = .init(kind: kind, indent: kind.isList ? line.indent : 0)
            }
        }
    }

    func indent(by amount: Int) {
        changeLines { $0.indent = min(max($0.indent + amount, 0), RichText.Line.maxIndent) }
    }

    private func changeLines(_ change: (inout RichText.Line) -> Void) {
        finishComposing()
        edit {
            for index in textView.lineIndexes(in: textView.selectedRange) {
                var line = textView.lines[index]
                change(&line)
                textView.setLine(index, to: line)
            }
        }
        refreshAfterLineChange()
    }

    /// An empty last line gets its look from what would be typed there.
    func refreshAfterLineChange() {
        applyTypingLook()
        setNeedsLayout()
        invalidateIntrinsicContentSize()
    }

    func toggleCheck(line index: Int) {
        guard textView.lines.indices.contains(index), textView.lines[index].kind == .check else { return }
        var line = textView.lines[index]
        line.isChecked.toggle()
        edit { textView.setLine(index, to: line) }
        refreshAfterLineChange()
    }

    /// Ends a word that's half composed, so a command can change the text.
    func finishComposing() {
        guard textView.markedTextRange != nil else { return }
        textView.unmarkText()
        textView.settle()
    }

    // MARK: - Links

    var currentLink: (words: String, address: String)? {
        guard let range = linkRange, let link = textView.look(at: range.location).link else { return nil }
        return (words(in: range), link)
    }

    /// The whole link the cursor is in, or that the selection starts in.
    private var linkRange: NSRange? {
        let selection = textView.selectedRange
        let line = textView.lineRanges[textView.lineIndex(at: selection.location)]
        let candidates = selection.length > 0 ? [selection.location] : [selection.location, selection.location - 1]
        guard let start = candidates.first(where: { line.contains($0) && textView.look(at: $0).link != nil }) else { return nil }
        let link = textView.look(at: start).link
        return textView.looks(in: line).reduce(nil as NSRange?) { found, run in
            if let found, found.upperBound > start, found.upperBound < run.start || run.look.link != link { return found }
            guard run.look.link == link else { return nil }
            return found.map { NSUnionRange($0, run.range) } ?? run.range
        }
    }

    func setLink(_ link: String?, words: String) {
        finishComposing()
        let address = link.flatMap { NoteLink.address(from: $0) }
        guard link == nil || address != nil else { return }
        let selection = textView.selectedRange
        guard let target = selection.length > 0 ? selection : linkRange else {
            guard let link, let address else { return }
            var look = typingLook
            look.link = address
            let shown = RichTextEditor.cleaned(words.isEmpty ? link : words).replacing("\n", with: " ")
            insert(RichText(shown, runs: [.init(start: 0, length: shown.utf16.count, look: look)]), in: selection)
            return
        }
        if address == nil { unlinked.formUnion(NoteLink.links(in: self.words(in: target)).map(\.address)) }
        let shown = RichTextEditor.cleaned(words)
        let isNewWords = !shown.isEmpty && shown != self.words(in: target) && address != nil
        let length = isNewWords ? shown.utf16.count : target.length
        edit(selecting: NSRange(location: target.location + length, length: 0)) {
            if isNewWords {
                let look = textView.look(at: target.location)
                textView.textStorage.replaceCharacters(in: target, with: shown)
                textView.setLooks(in: NSRange(location: target.location, length: length)) { $0 = look }
            }
            textView.setLooks(in: NSRange(location: target.location, length: length)) { $0.link = address }
        }
        refreshTypingLook()
        controller.update(from: self)
    }
}

private extension NSRange {
    func contains(_ index: Int) -> Bool { index >= location && index < upperBound }
}
