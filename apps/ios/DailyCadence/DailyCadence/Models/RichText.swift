import Foundation

/// Styled text in a note: the words, how each line looks (heading, bullet,
/// checkbox) and how stretches inside a line look (bold, color, link).
///
/// Styles are saved by meaning, `bold` or `fontId`, never as a resolved font
/// or color. The same note then looks right in dark mode, at any text size and
/// after a font or palette changes.
///
/// Positions count UTF-16 units, the same as `NSString` and `UITextView`.
struct RichText: Hashable, ExpressibleByStringLiteral {
    private(set) var text: String
    /// One per line of `text`, always.
    private(set) var lines: [Line]
    /// In order, never overlapping, never plain.
    private(set) var runs: [Run]

    struct Line: Hashable {
        var kind: Kind = .body
        var indent = 0
        /// Only for `check`.
        var isChecked = false

        static let maxIndent = 4

        enum Kind: String, CaseIterable {
            case body, title, heading, subheading, bullet, number, check

            var isList: Bool { self == .bullet || self == .number || self == .check }
        }
    }

    struct Look: Hashable, Codable {
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var isStruck = false
        /// From `FontRepository`.
        var fontId: String?
        /// Points at the standard text size.
        var size: Double?
        /// From `PaletteRepository`.
        var colorId: String?
        var highlightId: String?
        var link: String?

        static let plain = Look()
    }

    struct Run: Hashable {
        var start: Int
        var length: Int
        var look: Look
        var end: Int { start + length }
        var range: NSRange { NSRange(location: start, length: length) }
    }

    /// Repairs what doesn't fit: missing lines, runs past the end or on top of
    /// each other.
    init(_ text: String = "", lines: [Line] = [], runs: [Run] = []) {
        self.text = text.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
        let count = self.text.utf8.count { $0 == 0x0A } + 1
        self.lines = Array((lines + Array(repeating: Line(), count: max(0, count - lines.count))).prefix(count)).map { line in
            Line(kind: line.kind, indent: min(max(line.indent, 0), Line.maxIndent),
                 isChecked: line.kind == .check && line.isChecked)
        }
        let length = self.text.utf16.count
        self.runs = runs.sorted { $0.start < $1.start }.reduce(into: []) { result, run in
            let start = max(run.start, result.last?.end ?? 0, 0)
            let end = min(run.end, length)
            guard end > start, run.look != .plain else { return }
            if let last = result.last, last.end == start, last.look == run.look {
                result[result.count - 1].length += end - start
            } else {
                result.append(Run(start: start, length: end - start, look: run.look))
            }
        }
    }

    init(stringLiteral value: String) { self.init(value) }

    /// Items one per line, like a list of checkboxes.
    init(items: [(text: String, line: Line)]) {
        self.init(items.map { $0.text.replacing("\n", with: " ") }.joined(separator: "\n"), lines: items.map(\.line))
    }

    var length: Int { text.utf16.count }
    var isEmpty: Bool { text.isEmpty }
    /// Nothing in it but spaces and empty lines.
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
    var isPlain: Bool { runs.isEmpty && lines.allSatisfy { $0 == Line() } }

    // MARK: - Lines

    /// Where each line is, without its line break.
    var lineRanges: [NSRange] {
        var ranges: [NSRange] = []
        var start = 0
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            ranges.append(NSRange(location: start, length: part.utf16.count))
            start += part.utf16.count + 1
        }
        return ranges
    }

    struct Row: Hashable, Identifiable {
        /// Its place in the text.
        let id: Int
        let line: Line
        /// For a numbered line.
        let number: Int?
        let text: RichText
    }

    /// Each line on its own, numbered lines with their number.
    var rows: [Row] {
        let numbers = Self.numbers(for: lines)
        return lineRanges.enumerated().map { index, range in
            Row(id: index, line: lines[index], number: numbers[index], text: slice(range))
        }
    }

    /// A numbered list counts per indent, and starts over after another kind
    /// of line at the same or a lower indent.
    static func numbers(for lines: [Line]) -> [Int?] {
        var counts = Array(repeating: 0, count: Line.maxIndent + 1)
        return lines.map { line in
            for deeper in counts.indices where deeper > line.indent { counts[deeper] = 0 }
            guard line.kind == .number else {
                counts[line.indent] = 0
                return nil
            }
            counts[line.indent] += 1
            return counts[line.indent]
        }
    }

    mutating func toggleCheck(line index: Int) {
        guard lines.indices.contains(index), lines[index].kind == .check else { return }
        lines[index].isChecked.toggle()
    }

    var unchecked: RichText {
        RichText(text, lines: lines.map { Line(kind: $0.kind, indent: $0.indent) }, runs: runs)
    }

    // MARK: - Pieces

    /// One stretch of the text with its styles.
    func slice(_ range: NSRange) -> RichText {
        let start = min(max(range.location, 0), length)
        let end = min(max(range.location + range.length, start), length)
        let units = text.utf16
        let from = units.index(units.startIndex, offsetBy: start)
        let to = units.index(units.startIndex, offsetBy: end)
        let before = units[..<from].count { $0 == 0x0A }
        let part = String(text[from..<to])
        let moved = runs.compactMap { run -> Run? in
            let low = max(run.start, start), high = min(run.end, end)
            return high > low ? Run(start: low - start, length: high - low, look: run.look) : nil
        }
        return RichText(part, lines: Array(lines[before...]), runs: moved)
    }

    /// Adds `other` on a new line.
    mutating func append(_ other: RichText) {
        if isEmpty, lines == [Line()] { self = other; return }
        let offset = length + 1
        self = RichText(
            text + "\n" + other.text, lines: lines + other.lines,
            runs: runs + other.runs.map { Run(start: $0.start + offset, length: $0.length, look: $0.look) }
        )
    }

    /// Without spaces and empty lines at either end.
    var trimmed: RichText {
        guard let first = text.firstIndex(where: { !$0.isWhitespace }),
              let last = text.lastIndex(where: { !$0.isWhitespace }) else { return RichText() }
        let start = text.utf16.distance(from: text.startIndex, to: first)
        let end = text.utf16.distance(from: text.startIndex, to: text.index(after: last))
        return start == 0 && end == length ? self : slice(NSRange(location: start, length: end - start))
    }
}

// MARK: - Saving

/// `{"text": "…", "rich": {"v": 1, "lines": […], "runs": […]}}`. Plain text has
/// no `rich`. Versions of the app from before styles read `text` alone.
extension RichText: Codable {
    private enum Key: String, CodingKey { case text, rich }

    init(from decoder: Decoder) throws {
        // Drafts and unsent notes from earlier versions held an AttributedString.
        guard let c = try? decoder.container(keyedBy: Key.self), c.contains(.text) else {
            self.init(String(try AttributedString(from: decoder).characters))
            return
        }
        self.init(try c.decode(String.self, forKey: .text), styles: try? c.decodeIfPresent(Styles.self, forKey: .rich))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(styles, forKey: .rich)
    }

    init(_ text: String, styles: Styles?) {
        var lines: [Line] = []
        for saved in styles?.lines ?? [] where saved.i >= 0 && saved.i < 100_000 {
            while lines.count <= saved.i { lines.append(Line()) }
            lines[saved.i] = Line(kind: saved.kind.flatMap(Line.Kind.init) ?? .body, indent: saved.indent ?? 0,
                                  isChecked: saved.checked ?? false)
        }
        self.init(text, lines: lines, runs: (styles?.runs ?? []).map(\.run))
    }

    /// `nil` when there's nothing to keep besides the words.
    var styles: Styles? {
        guard !isPlain else { return nil }
        return Styles(
            v: 1,
            lines: lines.enumerated().compactMap { index, line in
                line == Line() ? nil : Styles.SavedLine(
                    i: index, kind: line.kind == .body ? nil : line.kind.rawValue,
                    indent: line.indent == 0 ? nil : line.indent, checked: line.isChecked ? true : nil
                )
            },
            runs: runs.map(Styles.SavedRun.init)
        )
    }

    struct Styles: Codable, Hashable {
        var v: Int?
        var lines: [SavedLine]?
        var runs: [SavedRun]?

        struct SavedLine: Codable, Hashable {
            var i: Int
            var kind: String?
            var indent: Int?
            var checked: Bool?
        }

        struct SavedRun: Codable, Hashable {
            var start: Int
            var len: Int
            var b, i, u, s: Bool?
            var font: String?
            var size: Double?
            var color: String?
            var highlight: String?
            var link: String?

            init(_ run: Run) {
                start = run.start
                len = run.length
                b = run.look.isBold ? true : nil
                i = run.look.isItalic ? true : nil
                u = run.look.isUnderlined ? true : nil
                s = run.look.isStruck ? true : nil
                font = run.look.fontId
                size = run.look.size
                color = run.look.colorId
                highlight = run.look.highlightId
                link = run.look.link
            }

            var run: Run {
                Run(start: start, length: min(max(len, 0), 10_000_000), look: Look(
                    isBold: b ?? false, isItalic: i ?? false, isUnderlined: u ?? false, isStruck: s ?? false,
                    fontId: font, size: size, colorId: color, highlightId: highlight, link: link
                ))
            }
        }
    }
}
