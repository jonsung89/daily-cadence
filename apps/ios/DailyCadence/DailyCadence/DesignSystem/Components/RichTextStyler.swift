import SwiftUI

extension NSAttributedString.Key {
    /// The `RichText.Look` a stretch was given. Fonts and colors are worked out
    /// from it, never the other way round.
    static let noteLook = NSAttributedString.Key("DailyCadence.look")
}

/// Turns looks and kinds of line into fonts, colors and spacing, the same on
/// the note page and on cards.
struct RichTextStyler: Equatable {
    /// Body size at the standard text size. Headings follow it.
    let size: CGFloat
    let foreground: Color
    let textSize: DynamicTypeSize
    /// Tighter, for cards.
    let isCompact: Bool
    /// Makes links open when tapped.
    let opensLinks: Bool

    /// How much the reader's text size enlarges everything.
    let scale: CGFloat
    let ink: UIColor
    let secondary: UIColor

    init(
        size: CGFloat = 16, foreground: Color = .DS.ink, textSize: DynamicTypeSize = .large,
        isCompact: Bool = false, opensLinks: Bool = false
    ) {
        self.size = size
        self.foreground = foreground
        self.textSize = textSize
        self.isCompact = isCompact
        self.opensLinks = opensLinks
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(textSize))
        scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 100, compatibleWith: traits) / 100 * size / 16
        let ink = UIColor(foreground)
        self.ink = ink
        secondary = UIColor { ink.resolvedColor(with: $0).withAlphaComponent(0.72) }
    }

    static func == (a: Self, b: Self) -> Bool {
        a.size == b.size && a.foreground == b.foreground && a.textSize == b.textSize
            && a.isCompact == b.isCompact && a.opensLinks == b.opensLinks
    }

    // MARK: - Look

    func font(_ look: RichText.Look = .plain, line: RichText.Line = .init()) -> UIFont {
        let (size, weight): (Double, Int) = switch line.kind {
        case .title: (24, 700)
        case .heading: (20, 600)
        case .subheading: (17, 600)
        case .body, .bullet, .number, .check: (16, 400)
        }
        let definition = look.fontId.flatMap { FontRepository.shared.font(id: $0) } ?? FontRepository.shared.defaultFont()
        return definition.uiFont(
            size: (look.size ?? size) * scale,
            weight: look.isBold ? max(700, weight + 100) : look.link != nil ? max(500, weight) : weight,
            isItalic: look.isItalic
        )
    }

    func color(_ look: RichText.Look, line: RichText.Line) -> UIColor {
        if look.link != nil { return Self.link }
        if let id = look.colorId, let color = Self.textColor(id) { return color }
        return line.isChecked ? secondary : ink
    }

    func highlight(_ look: RichText.Look) -> UIColor? {
        look.highlightId.flatMap(Self.highlightColor)
    }

    static func isUnderlined(_ look: RichText.Look) -> Bool { look.isUnderlined || look.link != nil }
    static func isStruck(_ look: RichText.Look, line: RichText.Line) -> Bool { look.isStruck || line.isChecked }

    static let link = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x8CC3DD) : UIColor(hex: 0x245F7A) }

    // The same instance every time: a changing color never equals a second one
    // made alike, and the text would be styled again at every letter.
    private static var colors: [String: UIColor] = [:]

    private static func textColor(_ id: String) -> UIColor? {
        if let known = colors[id] { return known }
        colors[id] = PaletteRepository.shared.swatch(id: id).map { UIColor($0.color()) }
        return colors[id]
    }

    private static func highlightColor(_ id: String) -> UIColor? {
        if let known = colors[id] { return known }
        colors[id] = NoteHighlight(id: id)?.uiColor
        return colors[id]
    }

    // MARK: - Lines

    /// Room beside a list line for its bullet, number or checkbox.
    func gutter(_ line: RichText.Line) -> CGFloat {
        switch line.kind {
        case .check: boxSize + (isCompact ? 8 : 10) * scale
        case .bullet: (isCompact ? 17 : 28) * scale
        case .number: (isCompact ? 24 : 30) * scale
        case .body, .title, .heading, .subheading: 0
        }
    }

    func indent(_ line: RichText.Line) -> CGFloat {
        CGFloat(line.indent) * (isCompact ? 16 : 24) * scale
    }

    var boxSize: CGFloat { (isCompact ? 20 : 22) * scale }

    /// Between the lines of one paragraph.
    func leading(_ line: RichText.Line) -> CGFloat {
        switch line.kind {
        case .title: 0
        case .heading, .subheading: 2 * scale
        case .body, .bullet, .number, .check: 4 * scale
        }
    }

    func spacing(_ line: RichText.Line) -> (above: CGFloat, below: CGFloat) {
        switch line.kind {
        case .title, .heading, .subheading:
            return isCompact ? (4 * scale, 2 * scale) : (10 * scale, 2 * scale)
        case .body:
            return isCompact ? (0, 0) : (0, 6 * scale)
        case .bullet, .number:
            return isCompact ? (0, 0) : (3 * scale, 3 * scale)
        case .check:
            let height = font().lineHeight + leading(line)
            let gap = isCompact ? max(4, rowHeight - height) : max(10, 44 - height)
            return (gap / 2, gap / 2)
        }
    }

    /// Of a checklist line on a card.
    var rowHeight: CGFloat { max(30, 28 * scale) }

    func paragraphStyle(_ line: RichText.Line, isRightToLeft: Bool = false) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent(line) + gutter(line)
        style.headIndent = style.firstLineHeadIndent
        style.lineSpacing = leading(line)
        (style.paragraphSpacingBefore, style.paragraphSpacing) = spacing(line)
        // Left to itself the text goes to the right, but its indent stays left.
        if isRightToLeft { style.baseWritingDirection = .rightToLeft }
        return style
    }

    // MARK: - UIKit text

    func attributes(_ look: RichText.Look, line: RichText.Line, isRightToLeft: Bool = false) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [
            .noteLook: look,
            .font: font(look, line: line),
            .foregroundColor: color(look, line: line),
            .paragraphStyle: paragraphStyle(line, isRightToLeft: isRightToLeft),
        ]
        if Self.isUnderlined(look) { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if Self.isStruck(look, line: line) { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let highlight = highlight(look) { result[.backgroundColor] = highlight }
        if opensLinks, let link = Self.address(look) { result[.link] = link }
        return result
    }

    /// A pasted or saved link could be of any kind. Only web and email open.
    private static func address(_ look: RichText.Look) -> URL? {
        look.link.flatMap { NoteLink.address(from: $0) }.flatMap(URL.init(string:))
    }

    // MARK: - SwiftUI text

    /// One line of text for `Text`.
    func attributed(_ row: RichText.Row) -> AttributedString {
        let words = row.text.text as NSString
        return row.text.stretches.reduce(into: AttributedString()) { result, stretch in
            var part = AttributedString(words.substring(with: stretch.range))
            let look = stretch.look
            part.swiftUI.font = Font(font(look, line: row.line) as CTFont)
            part.swiftUI.foregroundColor = Color(uiColor: color(look, line: row.line))
            if Self.isUnderlined(look) { part.swiftUI.underlineStyle = .single }
            if Self.isStruck(look, line: row.line) { part.swiftUI.strikethroughStyle = .single }
            if let highlight = highlight(look) { part.swiftUI.backgroundColor = Color(uiColor: highlight) }
            if let link = Self.address(look) { part.link = link }
            result += part
        }
    }
}

extension StringProtocol {
    /// Goes by the first letter, as the system does.
    var startsRightToLeft: Bool {
        guard let letter = unicodeScalars.first(where: \.properties.isAlphabetic) else { return false }
        return switch letter.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }
}

extension RichText {
    /// The whole text in order, plain stretches included.
    var stretches: [Run] {
        var result: [Run] = []
        var end = 0
        for run in runs {
            if run.start > end { result.append(Run(start: end, length: run.start - end, look: .plain)) }
            result.append(run)
            end = run.end
        }
        if end < length { result.append(Run(start: end, length: length - end, look: .plain)) }
        return result
    }
}
