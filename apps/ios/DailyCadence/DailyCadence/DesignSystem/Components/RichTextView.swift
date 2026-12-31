import SwiftUI

/// A note's text on a card. Checkboxes can be tapped when `onToggle` is set.
struct RichTextView: View {
    let text: RichText
    var size: CGFloat = 15
    var foreground: Color = .DS.ink
    /// The most lines of the note to show. The rest is summed up as "3 more".
    var maxRows: Int?
    var cutout: TextCutout?
    var onToggle: ((Int) -> Void)?

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let styler = RichTextStyler(size: size, foreground: foreground, textSize: textSize, isCompact: true, opensLinks: true)
        let shown = min(maxRows ?? .max, text.lines.count)
        VStack(alignment: .leading, spacing: 0) {
            if let cutout {
                WrappedRichText(text: text.prefix(lines: shown), styler: styler, cutout: cutout, onToggle: onToggle)
            } else {
                ForEach(text.rows.prefix(shown)) { row in
                    RichTextRow(row: row, styler: styler, onToggle: onToggle.map { toggle in { toggle(row.id) } })
                }
            }
            if text.lines.count > shown {
                Text("\(text.lines.count - shown) more")
                    .font(Font(styler.font(.init(size: 14)) as CTFont))
                    .foregroundStyle(Color(uiColor: styler.secondary))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RichTextRow: View {
    let row: RichText.Row
    let styler: RichTextStyler
    let onToggle: (() -> Void)?

    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let spacing = styler.spacing(row.line)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            marker
            Text(row.text.isEmpty ? blank : styler.attributed(row))
                .lineSpacing(styler.leading(row.line))
                .padding(.bottom, styler.leading(row.line))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(isTickable && !hasLink)
        }
        .padding(.leading, styler.indent(row.line))
        .padding(.top, row.id == 0 && row.line.isHeading ? 0 : spacing.above)
        .padding(.bottom, spacing.below)
        .environment(\.layoutDirection, row.text.text.startsRightToLeft ? .rightToLeft : layoutDirection)
        .accessibilityElement(children: isTickable ? .contain : .combine)
        .accessibilityAddTraits(row.line.isHeading ? .isHeader : [])
    }

    private var isTickable: Bool { row.line.kind == .check && onToggle != nil }
    private var hasLink: Bool { row.text.runs.contains { $0.look.link != nil } }

    /// An empty line is as tall as one with words.
    private var blank: AttributedString {
        var space = AttributedString(" ")
        space.swiftUI.font = Font(styler.font(line: row.line) as CTFont)
        return space
    }

    @ViewBuilder
    private var marker: some View {
        let gutter = styler.gutter(row.line)
        switch row.line.kind {
        case .check:
            CheckboxButton(row: row, styler: styler, onToggle: onToggle)
                .frame(width: gutter, alignment: .leading)
        case .bullet, .number:
            Text(row.number.map { "\($0)." } ?? "•")
                .font(Font(styler.font(.init(isBold: true)) as CTFont))
                .foregroundStyle(styler.foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: gutter, alignment: .leading)
                .accessibilityHidden(row.number == nil)
        case .body, .title, .heading, .subheading:
            EmptyView()
        }
    }
}

private struct CheckboxButton: View {
    let row: RichText.Row
    let styler: RichTextStyler
    let onToggle: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var taps = 0

    var body: some View {
        if let onToggle {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22), onToggle)
                taps += 1
            } label: {
                // More to tap than there is to see, without moving the text.
                mark
                    .padding(.leading, 6)
                    .frame(width: 44, height: max(styler.rowHeight, styler.boxSize), alignment: .leading)
                    .contentShape(.rect)
                    .padding(.leading, -6)
            }
            .buttonStyle(.plain)
            .padding(.vertical, (styler.boxSize - max(styler.rowHeight, styler.boxSize)) / 2)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHeight / 2 }
            .accessibilityLabel(row.text.isEmpty ? "Empty item" : row.text.text)
            .accessibilityValue(value)
            .sensoryFeedback(.impact(weight: .light), trigger: taps)
        } else {
            mark
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHeight / 2 }
                .accessibilityElement()
                .accessibilityLabel(value)
        }
    }

    private var value: String { row.line.isChecked ? "Done" : "Not done" }
    private var capHeight: CGFloat { styler.font().capHeight }

    private var mark: some View {
        CheckboxMark(isChecked: row.line.isChecked, size: styler.boxSize, edge: Color(uiColor: styler.secondary))
    }
}

private extension RichText {
    func prefix(lines count: Int) -> RichText {
        guard count < lines.count else { return self }
        return slice(NSRange(location: 0, length: count > 0 ? lineRanges[count - 1].upperBound : 0))
    }
}
