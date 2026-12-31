import SwiftUI

/// The title of a note while it's being written. UIKit, because Return hands
/// the keyboard straight to the text below: SwiftUI's field lets go of it
/// first, and letters typed quickly after Return got lost.
struct NoteTitleField: UIViewRepresentable {
    let title: String
    let prompt: String
    let label: String
    let style: TextStyle?
    @Binding var isFocused: Bool
    /// Gets a line break along with what's around it when Return is pressed.
    let onChange: (String) -> Void
    /// The title as it is now. SwiftUI can bring an older one.
    let current: () -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> TitleTextView {
        let view = TitleTextView()
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: TitleTextView, context: Context) {
        context.coordinator.field = self
        let styler = RichTextStyler(textSize: context.environment.dynamicTypeSize)
        let font = styler.font(.init(fontId: style?.fontId, size: 22), line: .init(kind: .heading))
        if view.font != font { view.font = font }
        view.textColor = UIColor(style.resolvedColor(default: Color.DS.ink))
        view.tintColor = UIColor(Color.DS.sageDeep)
        view.promptLabel.font = font
        view.promptLabel.text = prompt
        view.accessibilityLabel = label
        view.accessibilityHint = title.isEmpty ? prompt : nil
        view.show(current())
        view.wantsFocus = isFocused
        view.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TitleTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        let height = max(uiView.textHeight(for: width), uiView.isEmpty ? uiView.promptLabel.sizeThatFits(size).height : 0)
        return CGSize(width: width, height: max(44, ceil(height)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var field: NoteTitleField

        init(_ field: NoteTitleField) { self.field = field }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText new: String) -> Bool {
            guard new.contains(where: \.isNewline), view.markedTextRange == nil else { return true }
            let whole = (view.text as NSString).replacingCharacters(in: range, with: new)
            // Pasted lines may start or end with a break. Only Return is one alone.
            field.onChange(new.count == 1 ? whole : whole.trimmingCharacters(in: .newlines))
            (view as? TitleTextView)?.show(field.current())
            return false
        }

        func textViewDidChange(_ view: UITextView) {
            (view as? TitleTextView)?.updatePrompt()
            field.onChange(view.text)
            view.invalidateIntrinsicContentSize()
        }

        func textViewDidBeginEditing(_ view: UITextView) { if !field.isFocused { field.isFocused = true } }
        func textViewDidEndEditing(_ view: UITextView) { if field.isFocused { field.isFocused = false } }
    }
}

final class TitleTextView: UITextView {
    let promptLabel = UILabel()

    /// Focus asked for by the page. Waits for the view to be on screen.
    var wantsFocus = false {
        didSet { if wantsFocus != oldValue { follow() } }
    }

    var isEmpty: Bool { textStorage.length == 0 }

    init() {
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        returnKeyType = .next
        adjustsFontForContentSizeCategory = false
        promptLabel.numberOfLines = 0
        promptLabel.textColor = UIColor(Color.DS.ink).withAlphaComponent(0.4)
        promptLabel.isAccessibilityElement = false
        addSubview(promptLabel)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

    /// The note page has its own undo.
    override var undoManager: UndoManager? { nil }

    func show(_ title: String) {
        if text != title, markedTextRange == nil { text = title }
        updatePrompt()
    }

    func updatePrompt() { promptLabel.isHidden = !isEmpty }

    /// Without the room above it.
    func textHeight(for width: CGFloat) -> CGFloat {
        sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height - textContainerInset.top
    }

    private func follow() {
        guard window != nil else { return }
        // SwiftUI is in the middle of an update.
        DispatchQueue.main.async { [weak self] in
            guard let self, window != nil, wantsFocus != isFirstResponder else { return }
            if wantsFocus { becomeFirstResponder() } else { resignFirstResponder() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if wantsFocus { follow() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // One line sits in the middle of the height a finger needs.
        let top = max(0, (bounds.height - textHeight(for: bounds.width)) / 2)
        if abs(textContainerInset.top - top) > 0.5 { textContainerInset = UIEdgeInsets(top: top, left: 0, bottom: 0, right: 0) }
        let size = promptLabel.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        promptLabel.frame = CGRect(x: 0, y: max(0, (bounds.height - size.height) / 2), width: bounds.width, height: size.height)
    }
}
