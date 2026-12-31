import UIKit

extension RichTextEditor {
    /// Copies made in a note keep their styles when pasted in a note.
    static let clipboardType = "com.jonsung.DailyCadence.rich-text"

    func copySelection(to board: UIPasteboard = .general) {
        guard let copied = selectedRichText else { return }
        var item: [String: Any] = ["public.utf8-plain-text": copied.text]
        if !copied.isPlain, let data = try? JSONEncoder().encode(copied) { item[Self.clipboardType] = data }
        board.setItems([item])
    }

    /// A few words out of a heading or a list are only words.
    private var selectedRichText: RichText? {
        let selection = textView.selectedRange
        guard selection.length > 0 else { return nil }
        let part = textView.richText.slice(selection)
        let first = textView.lineRanges[textView.lineIndex(at: selection.location)]
        guard selection.location > first.location || selection.upperBound < first.upperBound else { return part }
        return RichText(part.text, lines: [.init()] + part.lines.dropFirst(), runs: part.runs)
    }

    func paste(from board: UIPasteboard) {
        if let data = board.data(forPasteboardType: Self.clipboardType),
           let own = try? JSONDecoder().decode(RichText.self, from: data) {
            return replaceSelection(with: own)
        }
        guard let words = board.string ?? board.url?.absoluteString else { return }
        let links = Self.links(rtf: board.data(forPasteboardType: "public.rtf"), html: board.data(forPasteboardType: "public.html"))
        replaceSelection(with: Self.richText(Self.cleaned(words), links: links))
    }

    func replaceSelection(with text: RichText) {
        insert(text, in: textView.selectedRange)
    }

    /// Puts text in and leaves the cursor after it. Plain words take on the
    /// look around them.
    func insert(_ new: RichText, in range: NSRange) {
        let first = textView.lineIndex(at: range.location)
        let startsLine = textView.lineRanges[first].location == range.location
        let look = typingLook
        let length = new.length
        edit(selecting: NSRange(location: range.location + length, length: 0)) {
            textView.textStorage.replaceCharacters(in: range, with: new.text)
            textView.setLooks(in: NSRange(location: range.location, length: length)) { $0 = look }
            for run in new.runs {
                textView.setLooks(in: NSRange(location: range.location + run.start, length: run.length)) { $0 = run.look }
            }
            if new.lines.contains(where: { $0 != .init() }) {
                for (index, line) in new.lines.enumerated() where index > 0 || (startsLine && line.kind != .body) {
                    textView.setLine(first + index, to: line)
                }
            }
            linkAddresses(in: NSRange(location: range.location, length: length))
        }
        refreshTypingLook(length > 0 && new.runs.isEmpty ? look : nil)
        controller.update(from: self)
    }

    // MARK: - From other apps

    typealias PastedLink = (words: String, address: String)

    static func richText(_ words: String, links: [PastedLink]) -> RichText {
        let whole = words as NSString
        var runs: [RichText.Run] = []
        var from = 0
        // In the order they come, so a word that's there twice gets the right one.
        for link in links {
            let found = whole.range(of: link.words, options: [], range: NSRange(location: from, length: whole.length - from))
            guard found.location != NSNotFound, found.length > 0 else { continue }
            runs.append(.init(start: found.location, length: found.length, look: .init(link: link.address)))
            from = found.upperBound
        }
        return RichText(words, runs: runs)
    }

    static func links(rtf: Data?, html: Data?) -> [PastedLink] {
        if let rtf, let text = try? NSAttributedString(
            data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil
        ) {
            var links: [PastedLink] = []
            text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                let address = (value as? URL)?.absoluteString ?? value as? String
                guard let address = address.flatMap({ NoteLink.address(from: $0) }) else { return }
                links.append((text.attributedSubstring(from: range).string, address))
            }
            return links
        }
        // Read by hand: the system's HTML reader loads the page's images from the web.
        guard let html, let source = String(data: html, encoding: .utf8) else { return [] }
        return source.matches(of: /(?is)<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)<\/a>/).compactMap { match in
            let words = plain(String(match.2).replacing(/<[^>]+>/, with: "")).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, let address = NoteLink.address(from: plain(String(match.1))) else { return nil }
            return (words, address)
        }
    }

    private static func plain(_ html: String) -> String {
        [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", "\u{A0}"), ("&amp;", "&")]
            .reduce(html) { $0.replacing($1.0, with: $1.1) }
    }
}
