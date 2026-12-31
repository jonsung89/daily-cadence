import SwiftUI

/// Connects the toolbar and its panels to whichever text has the cursor.
/// `RichTextField`s report to it; the toolbar reads from it and sends commands.
///
/// Commands go to the text that had the cursor last, so they still work while
/// a panel's own field has the keyboard.
@Observable
final class RichTextController {
    /// Where the cursor is, or was when the keyboard went away. Photos go here.
    var position: NoteDraftStore.Position?
    /// A text field has the cursor.
    var isEditing = false
    /// How the selected words look, or the next ones typed.
    var look = RichText.Look.plain
    /// The line the cursor is on. With several lines selected, the first.
    var line = RichText.Line()
    /// Empty when nothing is selected.
    var selectedText = ""
    /// Hides the keyboard but keeps the cursor and the selection, so a panel
    /// can take its place. A tap in the text sets it back to false.
    var hidesKeyboard = false {
        didSet { if hidesKeyboard != oldValue { active?.textView.reloadInputViews() } }
    }

    /// Gets the commands while no text has had the cursor yet, like when it's
    /// still in the title.
    @ObservationIgnored var fallback: UUID?
    @ObservationIgnored private(set) weak var active: RichTextEditor?
    @ObservationIgnored private let editors = NSMapTable<NSUUID, RichTextEditor>.strongToWeakObjects()
    /// Asked for before the text was on screen.
    @ObservationIgnored private var awaited: NoteDraftStore.Position?

    func toggle(_ style: WritableKeyPath<RichText.Look, Bool>) { active?.toggle(style) }
    func set<Value>(_ style: WritableKeyPath<RichText.Look, Value>, to value: Value) {
        active?.changeLook { $0[keyPath: style] = value }
    }
    /// Changes every selected line. Picking the kind a list line already has
    /// makes it plain text again.
    func setLine(_ kind: RichText.Line.Kind) { active?.setLine(kind) }
    func indent(by amount: Int) { active?.indent(by: amount) }
    /// Links the selection, or puts `words` in at the cursor and links them.
    /// Inside a link it changes that link. `nil` takes the link away. Does
    /// nothing with an address that isn't one; see `NoteLink.address`.
    func setLink(_ link: String?, words: String) { active?.setLink(link, words: words) }
    /// Ends a word still being put together, before the note changes around it.
    func finishComposing() { active?.commitComposing() }
    /// The words and address of the link the cursor is in.
    var currentLink: (words: String, address: String)? { active?.currentLink }

    /// Picks the text that commands go to, with the cursor at its end, if none
    /// was picked yet.
    func choose() {
        guard active == nil, let fallback, let editor = editors.object(forKey: fallback as NSUUID) else { return }
        active = editor
        editor.textView.selectedRange = NSRange(location: editor.textView.textStorage.length, length: 0)
        update(from: editor)
    }

    /// Brings the keyboard to the text that had the cursor last.
    func resume() {
        choose()
        active?.textView.becomeFirstResponder()
    }

    /// Moves the cursor. `offset` nil means the end.
    func focus(_ block: UUID, offset: Int? = nil) {
        let position = NoteDraftStore.Position(block: block, offset: offset ?? .max)
        guard let editor = editors.object(forKey: block as NSUUID), editor.window != nil else {
            awaited = position
            return
        }
        awaited = nil
        editor.focus(at: position.offset)
    }

    func endEditing() {
        awaited = nil
        active?.textView.resignFirstResponder()
    }

    // MARK: - From the fields

    func register(_ editor: RichTextEditor) {
        if editors.object(forKey: editor.id as NSUUID) !== editor {
            editors.setObject(editor, forKey: editor.id as NSUUID)
        }
        appeared(editor)
    }

    func appeared(_ editor: RichTextEditor) {
        guard editor.window != nil, let awaited, awaited.block == editor.id else { return }
        self.awaited = nil
        // Its text and size are still being set up.
        DispatchQueue.main.async { editor.focus(at: awaited.offset) }
    }

    func unregister(_ editor: RichTextEditor) {
        if editors.object(forKey: editor.id as NSUUID) === editor { editors.removeObject(forKey: editor.id as NSUUID) }
        guard active === editor else { return }
        active = nil
        if isEditing { isEditing = false }
    }

    func began(_ editor: RichTextEditor) {
        active = editor
        if !isEditing { isEditing = true }
        update(from: editor)
    }

    func ended(_ editor: RichTextEditor) {
        if active === editor, isEditing { isEditing = false }
    }

    /// Sets only what changed, so the toolbar isn't drawn again at every letter.
    func update(from editor: RichTextEditor) {
        guard active === editor else { return }
        let new = editor.selectionState
        if position != new.position { position = new.position }
        if look != new.look { look = new.look }
        if line != new.line { line = new.line }
        if selectedText != new.words { selectedText = new.words }
    }
}
