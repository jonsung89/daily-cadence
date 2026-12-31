import SwiftUI

/// The editable text of one `RichTextField`, with its list markers.
///
/// Edits go out through `onChange`; text comes in through `show`, which leaves
/// alone what's already there.
final class RichTextEditor: RichTextCanvas, UITextViewDelegate, UIGestureRecognizerDelegate {
    let controller: RichTextController
    var id = UUID()
    var onChange: (RichText) -> Void = { _ in }
    var onDeleteAtStart: () -> Void = {}
    var linePrompts: [String] = []
    var startingLook: RichText.Look? {
        didSet { if startingLook != oldValue, textView.textStorage.length == 0 { refreshTypingLook() } }
    }
    var placeholder = "" {
        didSet { textView.accessibilityLabel = placeholder.isEmpty ? "Note text" : placeholder }
    }

    /// How the next words typed will look.
    var typingLook = RichText.Look.plain
    /// Set while the system is making a change: the look to go on with after it.
    private var lookAfterChange: RichText.Look?
    /// Where a word ended, for turning it into a link.
    private var wordEnd: Int?
    /// What the view shows, as last sent out or taken in.
    private var known = RichText()
    /// Sent out before `known`, and not yet known to have been replaced by it.
    private var outdated: [RichText] = []
    private var latestShown = RichText()
    /// Addresses whose link was taken away, so typing on doesn't bring it back.
    var unlinked: Set<String> = []
    private var isShowing = false
    private var isRevealing = false

    init(controller: RichTextController) {
        self.controller = controller
        let textView = NoteTextView(frame: .zero, textContainer: nil)
        super.init(textView: textView)
        textView.editor = self
        textView.delegate = self
        textView.accessibilityLabel = "Note text"
        // Changes the text behind the delegate's back.
        textView.inlinePredictionType = .no
        textView.writingToolsBehavior = .limited
        textView.allowedWritingToolsResultOptions = .plainText
        textView.typingAttributes = textView.styler.attributes(.plain, line: .init())
        onToggle = { [weak self] in self?.toggleCheck(line: $0) }

        let tap = UITapGestureRecognizer(target: self, action: #selector(bringBackKeyboard))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        textView.addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardAppeared), name: UIResponder.keyboardDidShowNotification, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

    override func prompt(forLine index: Int) -> String? {
        if linePrompts.indices.contains(index), !linePrompts[index].isEmpty { return linePrompts[index] }
        return index == 0 && textView.textStorage.length == 0 && !placeholder.isEmpty ? placeholder : nil
    }

    // MARK: - Text in and out

    func show(_ text: RichText) {
        latestShown = text
        if text == known { return outdated = [] }
        // While a word is being composed the view knows better.
        guard textView.markedTextRange == nil else { return }
        // SwiftUI can bring a view up to date with what it was before the last
        // letter. Taking that in would lose the letter.
        guard !outdated.contains(text) else { return checkAgain() }
        outdated = []
        known = text
        isShowing = true
        let selection = textView.selectedRange
        let changeEnd = textView.load(text)
        let end = textView.textStorage.length
        textView.selectedRange = changeEnd.map { NSRange(location: $0, length: 0) }
            ?? NSRange(location: min(selection.location, end), length: min(selection.length, end - min(selection.location, end)))
        isShowing = false
        refreshTypingLook()
        guard controller.active === self else { return }
        // SwiftUI is in the middle of an update.
        DispatchQueue.main.async { [self] in
            controller.update(from: self)
            revealCursor()
        }
    }

    /// It may be an undo after all, if nothing newer comes.
    private func checkAgain() {
        let sent = known
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, !outdated.isEmpty, known == sent else { return }
            outdated = []
            show(latestShown)
        }
    }

    /// Makes a change of our own and sends it out.
    func edit(selecting selection: NSRange? = nil, _ change: () -> Void) {
        let before = textView.selectedRange
        textView.inputDelegate?.textWillChange(textView)
        isShowing = true
        change()
        textView.settle()
        textView.selectedRange = selection ?? NSRange(
            location: min(before.location, textView.textStorage.length),
            length: min(before.length, textView.textStorage.length - min(before.location, textView.textStorage.length))
        )
        isShowing = false
        textView.inputDelegate?.textDidChange(textView)
        send()
    }

    private func send() {
        setNeedsLayout()
        invalidateIntrinsicContentSize()
        let text = textView.richText
        if text != known {
            outdated.append(known)
            known = text
            onChange(text)
        }
        controller.update(from: self)
        revealCursor()
    }

    func commitComposing() {
        guard textView.markedTextRange != nil else { return }
        finishComposing()
        send()
    }

    // MARK: - Typing

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText new: String) -> Bool {
        // Return can end a composed word without adding a line.
        guard textView.markedTextRange == nil else { return true }
        let clean = Self.cleaned(new)
        if clean != new {
            insert(RichText(clean), in: range)
            return false
        }
        if range.length == 0, handleTyped(new, at: range.location) { return false }
        // A corrected word keeps its look, and so does what's typed after a deletion.
        let replacesWord = range.length > 0 && (new.isEmpty || textView.selectedRange.length == 0)
        let look = replacesWord ? textView.look(at: range.location) : typingLook
        goOn(with: look)
        type(with: look, at: range.location)
        wordEnd = new == " " || new == "\n" ? range.location : nil
        return true
    }

    /// The look to type with after the change that's about to happen.
    func goOn(with look: RichText.Look) { lookAfterChange = look }

    /// Line breaks from elsewhere come in several kinds. A note has one.
    static func cleaned(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { "\r\u{85}\u{2028}\u{2029}\u{FFFC}".unicodeScalars.contains($0) }) else { return text }
        return text.replacing("\r\n", with: "\n").replacing(/[\r\u{85}\u{2028}\u{2029}]/, with: "\n").replacing("\u{FFFC}", with: "")
    }

    func textViewDidChange(_ view: UITextView) { finishChange() }

    private func finishChange() {
        if textView.markedTextRange == nil {
            textView.settle()
            if let wordEnd { linkWord(endingAt: wordEnd) }
            refreshTypingLook(lookAfterChange)
            wordEnd = nil
            lookAfterChange = nil
        }
        send()
    }

    func textViewDidChangeSelection(_ view: UITextView) {
        guard !isShowing, textView.markedTextRange == nil else { return }
        refreshTypingLook(lookAfterChange)
        controller.update(from: self)
        if textView.selectedRange.length == 0 { revealCursor() }
        guard textView.unsettled != nil, lookAfterChange == nil else { return }
        // A composed word was finished without another change to report it.
        DispatchQueue.main.async { [weak self] in
            guard let self, textView.unsettled != nil, textView.markedTextRange == nil else { return }
            finishChange()
        }
    }

    /// Typing goes on with the look before the cursor, except that it doesn't
    /// make a link longer.
    func refreshTypingLook(_ look: RichText.Look? = nil) {
        let cursor = textView.selectedRange.location
        let line = textView.lineRanges[textView.lineIndex(at: cursor)]
        let source = cursor == line.location && line.length > 0 ? cursor : cursor - 1
        typingLook = look ?? (textView.textStorage.length == 0 ? startingLook : nil) ?? textView.look(at: source)
        let isInsideLink = cursor > line.location && cursor < line.upperBound
            && textView.look(at: cursor - 1).link == textView.look(at: cursor).link
        typingLook.link = isInsideLink ? textView.look(at: cursor).link : nil
        applyTypingLook()
    }

    func applyTypingLook() {
        guard textView.markedTextRange == nil else { return }
        type(with: typingLook, at: textView.selectedRange.location)
    }

    private func type(with look: RichText.Look, at cursor: Int) {
        let index = textView.lineIndex(at: cursor)
        textView.typingAttributes = textView.styler.attributes(
            look, line: textView.lines[index], isRightToLeft: textView.words(inLine: index).startsRightToLeft
        )
    }

    // MARK: - Focus

    func focus(at offset: Int) {
        textView.becomeFirstResponder()
        textView.selectedRange = NSRange(location: min(max(offset, 0), textView.textStorage.length), length: 0)
        revealCursor()
    }

    func textViewDidBeginEditing(_ view: UITextView) {
        controller.began(self)
        revealCursor()
    }

    func textViewDidEndEditing(_ view: UITextView) {
        controller.ended(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        controller.appeared(self)
    }

    /// Keeps the cursor above the keyboard. Waits for SwiftUI to make room for
    /// a new line first.
    func revealCursor() {
        guard textView.isFirstResponder, !isRevealing else { return }
        isRevealing = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isRevealing = false
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            guard let scroll = parent as? UIScrollView, let cursor = textView.selectedTextRange?.end else { return }
            scroll.layoutIfNeeded()
            let caret = textView.caretRect(for: cursor)
            guard caret.minY.isFinite, caret.height.isFinite else { return }
            scroll.scrollRectToVisible(textView.convert(caret.insetBy(dx: 0, dy: -12), to: scroll), animated: false)
        }
    }

    @objc private func keyboardAppeared() { revealCursor() }

    @objc private func bringBackKeyboard() {
        if controller.hidesKeyboard { controller.hidesKeyboard = false }
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}
