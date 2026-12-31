import Testing
import UIKit
@testable import DailyCadence

/// Types into the real text view, the way the keyboard does.
@MainActor
struct RichTextEditorTests {
    @MainActor
    final class Page {
        let controller = RichTextController()
        let editor: RichTextEditor
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        var sent = RichText()
        var changes = 0
        var deletedAtStart = 0

        init(_ text: RichText = RichText(), cursor: Int? = nil) {
            editor = RichTextEditor(controller: controller)
            editor.frame = window.bounds
            window.addSubview(editor)
            window.isHidden = false
            sent = text
            editor.onChange = { [unowned self] in sent = $0; changes += 1 }
            editor.onDeleteAtStart = { [unowned self] in deletedAtStart += 1 }
            editor.show(text)
            controller.register(editor)
            controller.began(editor)
            select(cursor ?? text.length)
        }

        var view: StyledTextView { editor.textView }

        func select(_ start: Int, _ length: Int = 0) {
            view.selectedRange = NSRange(location: start, length: length)
        }

        func type(_ words: String) {
            for letter in words {
                let range = view.selectedRange
                guard editor.textView(view, shouldChangeTextIn: range, replacementText: String(letter)) else { continue }
                view.insertText(String(letter))
            }
        }

        func backspace() { view.deleteBackward() }
        var kinds: [RichText.Line.Kind] { sent.lines.map(\.kind) }
    }

    @Test func usesTheModernTextSystemAndKeepsItWithACutout() {
        let page = Page("Some words")
        page.editor.cutout = TextCutout(side: .right, widthFraction: 0.44, aspectRatio: 1)
        page.editor.layoutIfNeeded()
        #expect(page.view.textLayoutManager != nil)
        #expect(page.editor.height(for: 390) >= 390 * 0.44)
    }

    @Test func textComesBackAsItWentIn() {
        let text = RichText(
            "Title 👩‍🌾\n\nbold red\n안녕 link\n", lines: [.init(kind: .title), .init(), .init(kind: .check, indent: 2, isChecked: true), .init(kind: .number), .init(kind: .bullet)],
            runs: [.init(start: 0, length: 5, look: .init(fontId: "playfair", size: 30)),
                   .init(start: 15, length: 4, look: .init(isBold: true, highlightId: "highlight.mint")),
                   .init(start: 27, length: 4, look: .init(link: "https://example.com"))]
        )
        let page = Page(text)
        #expect(page.view.richText == text)
        #expect(page.changes == 0)
    }

    @Test func typedLettersArriveOnceAndPlain() {
        let page = Page()
        page.type("Hi 안녕 👋")
        #expect(page.sent == RichText("Hi 안녕 👋"))
    }

    // MARK: - Return and Backspace

    @Test func returnGoesOnToAnItemThatsWaiting() {
        let page = Page(RichText("\n\n", lines: Array(repeating: .init(kind: .check), count: 3)), cursor: 0)
        page.type("Mint\nSage")
        #expect(page.sent == RichText("Mint\nSage\n", lines: Array(repeating: .init(kind: .check), count: 3)))
    }

    @Test func returnGoesOnWithAListUnticked() {
        let page = Page(RichText("Milk", lines: [.init(kind: .check, indent: 1, isChecked: true)]))
        page.type("\nEggs")
        #expect(page.sent == RichText("Milk\nEggs", lines: [.init(kind: .check, indent: 1, isChecked: true), .init(kind: .check, indent: 1)]))
    }

    @Test func returnInAnEmptyListLineStepsOut() {
        let page = Page(RichText("a\n", lines: [.init(kind: .bullet), .init(kind: .bullet, indent: 1)]))
        page.type("\n")
        #expect(page.sent.lines[1] == .init(kind: .bullet))
        page.type("\n")
        #expect(page.sent == RichText("a\n", lines: [.init(kind: .bullet), .init()]))
    }

    @Test func returnAfterAHeadingIsBodyAndBeforeItKeepsIt() {
        let page = Page(RichText("Day", lines: [.init(kind: .heading)]))
        page.type("\nx")
        #expect(page.kinds == [.heading, .body])
        page.select(0)
        page.type("\n")
        #expect(page.kinds == [.body, .heading, .body])
    }

    @Test func backspaceLeavesTheListBeforeJoiningLines() {
        let page = Page(RichText("a\nb", lines: [.init(), .init(kind: .check, indent: 1)]), cursor: 2)
        page.backspace()
        #expect(page.sent.lines[1] == .init(kind: .check))
        page.backspace()
        #expect(page.kinds == [.body, .body])
        page.backspace()
        #expect(page.sent == "ab")
        page.select(0)
        page.backspace()
        #expect(page.deletedAtStart == 1)
        #expect(page.sent == "ab")
    }

    @Test func deletingAnEmptyLineAboveAHeadingKeepsTheHeading() {
        let page = Page(RichText("\nDay", lines: [.init(), .init(kind: .heading)]), cursor: 1)
        page.backspace()
        #expect(page.sent == RichText("Day", lines: [.init(kind: .heading)]))
    }

    // MARK: - Shortcuts

    @Test(arguments: [("- ", RichText.Line.Kind.bullet), ("* ", .bullet), ("1. ", .number), ("[] ", .check), ("[ ] ", .check)])
    func shortcutsStartLists(typed: String, kind: RichText.Line.Kind) {
        let page = Page("Before\n")
        page.type(typed + "x")
        #expect(page.sent == RichText("Before\nx", lines: [.init(), .init(kind: kind)]))
    }

    @Test func aDashInsideALineStaysADash() {
        let page = Page()
        page.type("a - b")
        #expect(page.sent == "a - b")
    }

    // MARK: - Looks

    @Test func boldGoesOnUntilTurnedOff() {
        let page = Page()
        page.controller.toggle(\.isBold)
        #expect(page.controller.look.isBold)
        page.type("ab")
        page.controller.toggle(\.isBold)
        page.type("c")
        #expect(page.sent == RichText("abc", runs: [.init(start: 0, length: 2, look: .init(isBold: true))]))
    }

    @Test func boldSurvivesReplacingTheOnlyLetter() {
        // Korean keyboards take the letter back and put a fuller one in.
        let page = Page()
        page.controller.toggle(\.isBold)
        page.type("ㅎ")
        page.backspace()
        page.type("하")
        #expect(page.sent.runs.first?.look.isBold == true)
    }

    @Test func aSelectionOverSeveralLinesTakesCommands() {
        let page = Page("one\ntwo\nthree")
        page.select(1, 5)
        page.controller.toggle(\.isItalic)
        page.controller.setLine(.check)
        #expect(page.kinds == [.check, .check, .body])
        #expect(page.sent.runs == [.init(start: 1, length: 5, look: .init(isItalic: true))])
        #expect(page.controller.selectedText == "ne\ntw")
        #expect(page.controller.look.isItalic)
        page.controller.setLine(.check)
        #expect(page.kinds == [.body, .body, .body])
    }

    // MARK: - Links

    @Test func typedAddressesBecomeLinksThatDontGrow() {
        let page = Page()
        page.type("see example.com/a now")
        #expect(page.sent == RichText("see example.com/a now", runs: [.init(start: 4, length: 13, look: .init(link: "https://example.com/a"))]))
    }

    @Test func aLinkCanBeAddedChangedAndRemoved() {
        let page = Page("Map: ")
        page.controller.setLink("lakeloop.example.com/map", words: "Lake loop")
        #expect(page.sent.text == "Map: Lake loop")
        #expect(page.controller.currentLink?.address == "https://lakeloop.example.com/map")
        page.controller.setLink("https://example.com", words: "Trail")
        #expect(page.sent == RichText("Map: Trail", runs: [.init(start: 5, length: 5, look: .init(link: "https://example.com"))]))
        page.controller.setLink(nil, words: "")
        #expect(page.sent == "Map: Trail")
    }

    @Test(arguments: ["javascript:alert(1)", "file:///etc/hosts", "not a link", "https://", ""])
    func unsafeOrBrokenAddressesArentLinks(typed: String) {
        #expect(NoteLink.address(from: typed) == nil)
    }

    @Test func aRemovedLinkStaysAwayWhileTypingOn() {
        let page = Page()
        page.type("example.com ")
        page.select(4)
        page.controller.setLink(nil, words: "")
        page.type(" and more ")
        #expect(page.sent == "example.com and more  ")
    }

    @Test func onlyWebAndEmailLinksOpen() {
        func link(_ address: String) -> Any? {
            RichTextStyler(opensLinks: true).attributes(.init(link: address), line: .init())[.link]
        }
        #expect(link("https://example.com") != nil)
        #expect(link("shortcuts://run-shortcut?name=x") == nil)
    }

    // MARK: - Copy and paste

    private func board() -> UIPasteboard { UIPasteboard.withUniqueName() }

    @Test func copiesKeepTheirStylesBetweenNotes() {
        let board = board()
        let from = Page(RichText("Go\nNow", lines: [.init(kind: .check), .init(kind: .bullet)], runs: [.init(start: 3, length: 3, look: .init(isBold: true))]))
        from.select(0, 6)
        from.editor.copySelection(to: board)
        #expect(board.string == "Go\nNow")
        let to = Page("x\n")
        to.editor.paste(from: board)
        #expect(to.kinds == [.body, .check, .bullet])
        #expect(to.sent.runs == [.init(start: 5, length: 3, look: .init(isBold: true))])
    }

    @Test func pastesFromElsewhereArePlainWithLinks() {
        let board = board()
        board.setItems([[
            "public.utf8-plain-text": "Read this\r\nand www.example.com",
            "public.html": Data("<p style='color:red'><b>Read</b> <a class=\"x\" href=\"https://example.com/?a=1&amp;b=2\"><i>this</i></a></p>".utf8),
        ]])
        let page = Page(RichText("", lines: [.init(kind: .bullet)]))
        page.editor.paste(from: board)
        #expect(page.sent == RichText("Read this\nand www.example.com", lines: [.init(kind: .bullet), .init(kind: .bullet)], runs: [
            .init(start: 5, length: 4, look: .init(link: "https://example.com/?a=1&b=2")),
            .init(start: 14, length: 15, look: .init(link: "https://www.example.com")),
        ]))
    }

    // MARK: - Coming from outside

    @Test func undoPutsTheCursorWhereTheTextChanged() {
        let page = Page("one two three")
        page.editor.show("one three")
        #expect(page.view.richText == "one three")
        #expect(page.view.selectedRange.location == 5)
        #expect(page.changes == 0)
    }

    @Test func aLateUpdateDoesntTakeLettersBackButAnUndoDoes() async throws {
        let page = Page("a")
        page.type("b")
        page.type("c")
        page.editor.show("ab")
        #expect(page.view.text == "abc")
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.view.text == "ab")
    }

    @Test func composedTextIsLeftAlone() {
        let page = Page("a")
        page.view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        page.editor.show("something else")
        #expect(page.view.text == "aか")
        page.view.unmarkText()
        #expect(page.view.text == "aか")
        page.type("b")
        #expect(page.sent == "aかb")
    }

    @Test func aHalfWrittenWordIsSentBeforeTheNoteChanges() {
        let page = Page("a")
        page.view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        page.controller.finishComposing()
        #expect(page.view.markedTextRange == nil)
        #expect(page.sent == "aか")
        page.editor.show("b")
        #expect(page.view.text == "b")
    }

    @Test func emptyLastLineSitsBelowTheOthersWhereverTheCursorIs() {
        let page = Page(RichText("\n\n", lines: Array(repeating: .init(kind: .check), count: 3)), cursor: 0)
        func tops() -> [CGFloat] {
            (0...2).map { page.view.caretRect(for: page.view.position(from: page.view.beginningOfDocument, offset: $0)!).minY }
        }
        let before = tops()
        #expect(before[2] - before[1] > 40)
        page.select(2)
        #expect(tops() == before)
        let height = page.editor.height(for: 390)
        page.type("x")
        #expect(abs(page.editor.height(for: 390) - height) <= 1)
    }

    @Test func aLongNoteStaysQuickToTypeIn() {
        let line = "Some words that make up a fairly ordinary line of a long note. "
        let page = Page(RichText(Array(repeating: line, count: 850).joined(separator: "\n")), cursor: 200)
        page.editor.layoutIfNeeded()
        _ = page.editor.height(for: 390)
        let time = ContinuousClock().measure {
            for _ in 0..<20 {
                page.type("a")
                page.editor.layoutIfNeeded()
                _ = page.editor.height(for: 390)
            }
        }
        #expect(time / 20 < .milliseconds(100))
    }
}
