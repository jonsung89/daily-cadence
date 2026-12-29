import SwiftUI
import UIKit

/// The text of one checklist item. UIKit, because SwiftUI's growing text field
/// reports Return twice and can lose the cursor between rows, and with it what
/// is being typed.
struct ChecklistField: UIViewRepresentable {
    let id: UUID
    let registry: Registry
    let text: String
    let isDone: Bool
    /// Takes the cursor when it first appears.
    let startsEditing: Bool
    let onChange: (String) -> Void
    let onReturn: () -> Void
    let onPasteLines: ([String]) -> Void
    /// Backspace in an empty item.
    let onDeleteEmpty: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let view = Field()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .next
        view.accessibilityLabel = "Checklist item text"
        view.takesCursor = startsEditing
        view.onDeleteEmpty = { [weak coordinator = context.coordinator] in coordinator?.parent.onDeleteEmpty() }
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: Field, context: Context) {
        context.coordinator.parent = self
        registry.fields.setObject(view, forKey: id as NSUUID)
        view.style(text: text, isDone: isDone)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    /// The rows on screen, to put the cursor in one that's already there.
    final class Registry {
        let fields = NSMapTable<NSUUID, Field>.strongToWeakObjects()
        /// What's typed after Return, before the new row has the cursor.
        var heldText: String?
        func focus(_ id: UUID) { fields.object(forKey: id as NSUUID)?.becomeFirstResponder() }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ChecklistField
        init(_ parent: ChecklistField) { self.parent = parent }

        func textView(
            _ view: UITextView, shouldChangeTextIn range: NSRange, replacementText new: String
        ) -> Bool {
            if let held = parent.registry.heldText {
                parent.registry.heldText = new.isEmpty ? String(held.dropLast()) : held + new
                return false
            }
            guard new.contains(where: \.isNewline) else { return true }
            let lines = new.split(whereSeparator: \.isNewline).map(String.init)
            if lines.isEmpty {
                addNext(after: view, holding: "")
            } else {
                // The first line joins what's here; the rest become items.
                let joined = (view.text as NSString).replacingCharacters(in: range, with: lines[0])
                parent.onPasteLines([joined] + lines.dropFirst())
            }
            return false
        }

        func textViewDidChange(_ view: UITextView) {
            parent.onChange(view.text)
        }

        /// Return in an empty item ends the list, so no row follows to hold for.
        private func addNext(after view: UITextView, holding text: String) {
            if !view.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parent.registry.heldText = text
            }
            parent.onReturn()
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            (view as? Field)?.restyle()
            guard let held = parent.registry.heldText else { return }
            parent.registry.heldText = nil
            let line = held.prefix { !$0.isNewline }
            if !line.isEmpty { view.insertText(String(line)) }
            if line.count < held.count {
                addNext(after: view, holding: String(held.dropFirst(line.count + 1)))
            }
        }
        func textViewDidEndEditing(_ view: UITextView) { (view as? Field)?.restyle() }
    }

    final class Field: UITextView {
        var takesCursor = false
        var onDeleteEmpty: () -> Void = {}
        private var isDone = false

        private var bodyFont: UIFont {
            let font = UIFont(name: "Inter-Regular", size: 16) ?? .systemFont(ofSize: 16)
            return UIFontMetrics(forTextStyle: .body).scaledFont(for: font, compatibleWith: traitCollection)
        }

        func style(text new: String, isDone: Bool) {
            self.isDone = isDone
            // Resetting text that's half composed, as in Korean, would break it.
            if text != new, markedTextRange == nil { text = new }
            restyle()
        }

        /// Done items are struck through, except while being edited.
        func restyle() {
            guard markedTextRange == nil else { return }
            let isStruck = isDone && !isFirstResponder
            let attributes: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: UIColor(isStruck ? Color.DS.fg2 : Color.DS.ink),
                .strikethroughStyle: isStruck ? NSUnderlineStyle.single.rawValue : 0,
            ]
            textStorage.setAttributes(attributes, range: NSRange(location: 0, length: textStorage.length))
            typingAttributes = attributes
            tintColor = UIColor(Color.DS.sageDeep)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, takesCursor else { return }
            takesCursor = false
            // The item above is still in the middle of handling Return.
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }

        override func deleteBackward() {
            if text.isEmpty { onDeleteEmpty() } else { super.deleteBackward() }
        }
    }
}
