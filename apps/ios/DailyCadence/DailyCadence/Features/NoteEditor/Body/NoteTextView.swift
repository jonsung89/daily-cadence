import UIKit

/// The text view on the note page. What it does itself is only what UIKit asks
/// the text view for; the rest is in `RichTextEditor`.
final class NoteTextView: StyledTextView {
    weak var editor: RichTextEditor?

    /// The note page has its own undo, which covers the title and photos too.
    override var undoManager: UndoManager? { nil }

    // MARK: - Keyboard

    private let noKeyboard = UIView()

    override var inputView: UIView? {
        get { editor?.controller.hidesKeyboard == true ? noKeyboard : nil }
        set {}
    }

    override func deleteBackward() {
        if editor?.handleBackspace() != true { super.deleteBackward() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let commands = [
            UIKeyCommand(title: "Bold", action: #selector(toggleBoldface), input: "b", modifierFlags: .command),
            UIKeyCommand(title: "Italic", action: #selector(toggleItalics), input: "i", modifierFlags: .command),
            UIKeyCommand(title: "Underline", action: #selector(toggleUnderline), input: "u", modifierFlags: .command),
        ]
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands + (super.keyCommands ?? [])
    }

    // MARK: - Edit menu

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(toggleBoldface), #selector(toggleItalics), #selector(toggleUnderline):
            sender is UIKeyCommand || selectedRange.length > 0
        default:
            super.canPerformAction(action, withSender: sender)
        }
    }

    override func toggleBoldface(_ sender: Any?) { editor?.toggle(\.isBold) }
    override func toggleItalics(_ sender: Any?) { editor?.toggle(\.isItalic) }
    override func toggleUnderline(_ sender: Any?) { editor?.toggle(\.isUnderlined) }

    override func copy(_ sender: Any?) { editor?.copySelection() }
    override func cut(_ sender: Any?) {
        editor?.copySelection()
        editor?.replaceSelection(with: RichText())
    }
    override func paste(_ sender: Any?) { editor?.paste(from: .general) }
}
