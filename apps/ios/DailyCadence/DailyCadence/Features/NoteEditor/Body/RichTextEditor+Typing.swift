import UIKit

/// Lists that go on by themselves, and shortcuts for starting them.
extension RichTextEditor {
    /// Returns whether the change is already done.
    func handleTyped(_ new: String, at cursor: Int) -> Bool {
        let index = textView.lineIndex(at: cursor)
        let line = textView.lines[index]
        let range = textView.lineRanges[index]
        switch new {
        case "\n" where line.kind.isList && range.length == 0:
            stepBack(index)
            return true
        case "\n" where line.kind.isList && cursor == range.upperBound && hasEmptyItem(after: index):
            // On to the item that's waiting, not one more.
            textView.selectedRange = NSRange(location: textView.lineRanges[index + 1].location, length: 0)
            return true
        case "\t" where line.kind.isList:
            indent(by: 1)
            return true
        case " " where line.kind == .body:
            let typed = NSRange(location: range.location, length: cursor - range.location)
            guard typed.length <= 3, let kind = Self.shortcut((textView.textStorage.string as NSString).substring(with: typed)) else { return false }
            edit(selecting: NSRange(location: range.location, length: 0)) {
                textView.textStorage.replaceCharacters(in: typed, with: "")
                textView.setLine(index, to: .init(kind: kind, indent: line.indent))
            }
            refreshAfterLineChange()
            return true
        default:
            return false
        }
    }

    private func hasEmptyItem(after index: Int) -> Bool {
        guard textView.lines.indices.contains(index + 1) else { return false }
        let line = textView.lines[index], next = textView.lines[index + 1]
        return next.kind == line.kind && next.indent == line.indent && textView.lineRanges[index + 1].length == 0
    }

    private static func shortcut(_ typed: String) -> RichText.Line.Kind? {
        switch typed {
        case "-", "*": .bullet
        case "1.": .number
        case "[]", "[ ]": .check
        default: nil
        }
    }

    /// Returns whether Backspace is already dealt with.
    func handleBackspace() -> Bool {
        guard textView.markedTextRange == nil, textView.selectedRange.length == 0 else { return false }
        let cursor = textView.selectedRange.location
        let index = textView.lineIndex(at: cursor)
        guard cursor == textView.lineRanges[index].location else {
            goOn(with: textView.look(at: cursor - 1))
            return false
        }
        let line = textView.lines[index]
        if line.indent > 0 || line.kind.isList || (line.isHeading && textView.lineRanges[index].length == 0) {
            stepBack(index)
            return true
        }
        guard cursor == 0 else {
            goOn(with: typingLook)
            return false
        }
        onDeleteAtStart()
        return true
    }

    /// Out by one level, or out of the list.
    private func stepBack(_ index: Int) {
        var line = textView.lines[index]
        if line.indent > 0 { line.indent -= 1 } else { line = .init() }
        edit { textView.setLine(index, to: line) }
        refreshAfterLineChange()
    }

    // MARK: - Links

    func linkWord(endingAt end: Int) {
        let words = textView.textStorage.string as NSString
        guard end > 0, end <= words.length else { return }
        let line = textView.lineRanges[textView.lineIndex(at: end)]
        let before = words.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards,
                                            range: NSRange(location: line.location, length: end - line.location))
        let start = before.location == NSNotFound ? line.location : before.upperBound
        linkAddresses(in: NSRange(location: start, length: end - start))
    }

    func linkAddresses(in range: NSRange) {
        guard range.length > 3 else { return }
        for found in NoteLink.links(in: (textView.textStorage.string as NSString).substring(with: range)) where !unlinked.contains(found.address) {
            let place = NSRange(location: range.location + found.range.location, length: found.range.length)
            guard textView.looks(in: place).allSatisfy({ $0.look.link == nil }) else { continue }
            textView.setLooks(in: place) { $0.link = found.address }
        }
        textView.settle()
    }
}
