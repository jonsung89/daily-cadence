import SwiftUI
import Testing
@testable import DailyCadence

/// The field where it's used: in a SwiftUI scroll view, with the keyboard.
@MainActor
struct RichTextFieldTests {
    @Observable
    final class Note {
        var text = RichText((1...80).map { "Line \($0)" }.joined(separator: "\n"))
    }

    struct Screen: View {
        let note: Note
        let id: UUID
        let controller: RichTextController

        var body: some View {
            ScrollView {
                RichTextField(id: id, text: note.text, controller: controller, onChange: { note.text = $0 })
            }
        }
    }

    @Test func keepsTheCursorInViewAndTheSelectionWithoutAKeyboard() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let (note, id, controller) = (Note(), UUID(), RichTextController())
        // Before it's on screen, as after adding a photo.
        controller.focus(id)
        window.rootViewController = UIHostingController(rootView: Screen(note: note, id: id, controller: controller))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))

        let editor = try #require(controller.active)
        #expect(controller.isEditing)
        #expect(controller.position?.offset == note.text.length)
        for _ in 0..<5 where editor.textView(editor.textView, shouldChangeTextIn: editor.textView.selectedRange, replacementText: "\n") {
            editor.textView.insertText("\n")
        }
        try await Task.sleep(for: .seconds(1))
        #expect(note.text.lines.count == 85)
        let end = try #require(editor.textView.selectedTextRange?.end)
        let caret = editor.textView.convert(editor.textView.caretRect(for: end), to: window)
        #expect(window.bounds.contains(caret))

        note.text = RichText("Line one")
        try await Task.sleep(for: .milliseconds(300))
        #expect(editor.textView.text == "Line one")

        editor.textView.selectedRange = NSRange(location: 0, length: 4)
        controller.hidesKeyboard = true
        #expect(editor.textView.isFirstResponder)
        controller.toggle(\.isBold)
        #expect(note.text.runs == [.init(start: 0, length: 4, look: .init(isBold: true))])
        #expect(controller.selectedText == "Line")
        controller.endEditing()
        #expect(!controller.isEditing)
        #expect(controller.position?.block == id)
    }
}
