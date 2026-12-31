import Testing
import UIKit
@testable import DailyCadence

@MainActor
struct RichTextControllerTests {
    /// With the cursor still in the title, the toolbar has no text to act on.
    @Test func commandsReachTheTextBeforeItHasHadTheCursor() {
        let controller = RichTextController()
        let editor = RichTextEditor(controller: controller)
        var sent: RichText?
        editor.onChange = { sent = $0 }
        editor.show("Milk")
        controller.register(editor)

        controller.choose()
        controller.setLine(.check)
        #expect(sent == nil)

        controller.fallback = editor.id
        controller.choose()
        controller.setLine(.check)
        #expect(sent?.lines == [.init(kind: .check)])
        #expect(controller.position?.offset == 4)

        controller.setLink("example.com", words: "Shop")
        #expect(sent?.text == "MilkShop")
        #expect(sent?.runs.first?.look.link == "https://example.com")
    }

    @Test func anIdeasLookIsUsedForTheFirstWords() {
        let editor = RichTextEditor(controller: RichTextController())
        editor.startingLook = .init(isBold: true)
        editor.show("")
        #expect(editor.typingLook.isBold)
        editor.show("Plain")
        #expect(!editor.typingLook.isBold)
    }
}
