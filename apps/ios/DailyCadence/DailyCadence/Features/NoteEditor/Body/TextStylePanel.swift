import SwiftUI

/// Everything under "Aa". For the title only its font and color apply.
struct TextStylePanel: View {
    let controller: RichTextController
    let isTitle: Bool
    @Binding var titleStyle: TextStyle?
    let onClose: () -> Void

    @State private var isPickingColor = false

    var body: some View {
        NotePanelCard(title: isTitle ? "Title style" : "Text style", onClose: onClose) {
            VStack(alignment: .leading, spacing: 12) {
                if !isTitle {
                    kinds
                    VStack(spacing: 6) {
                        marks
                        lists
                    }
                }
                fonts
                VStack(alignment: .leading, spacing: 4) {
                    if !isTitle { size }
                    colors
                    if !isTitle { highlights }
                }
            }
        }
        .sheet(isPresented: $isPickingColor) { allColors }
    }

    // MARK: - Lines

    private var kinds: some View {
        PanelScrollRow(picked: controller.line.kind.rawValue) {
            kind(.title, "Title", size: 19, weight: .bold)
            kind(.heading, "Heading", size: 17, weight: .semibold)
            kind(.subheading, "Subheading", size: 15, weight: .semibold)
            kind(.body, "Body", size: 15, weight: .regular)
        }
    }

    private func kind(_ kind: RichText.Line.Kind, _ name: String, size: CGFloat, weight: Font.Weight) -> some View {
        Button { controller.setLine(kind) } label: {
            Text(name)
                .font(.DS.sans(size: size, weight: weight))
                .padding(.horizontal, 14)
        }
        .buttonStyle(PanelButtonStyle(look: controller.line.kind == kind ? .selected : .plain, expands: false))
        .id(kind.rawValue)
    }

    private var lists: some View {
        HStack(spacing: 6) {
            list(.bullet, "Bullet points", symbol: "list.bullet")
            list(.number, "Numbered list", symbol: "list.number")
            list(.check, "Checkboxes", symbol: "checklist")
            icon("Move left", symbol: "decrease.indent") { controller.indent(by: -1) }
                .disabled(controller.line.indent == 0)
            icon("Move right", symbol: "increase.indent") { controller.indent(by: 1) }
                .disabled(controller.line.indent == RichText.Line.maxIndent)
        }
    }

    private func list(_ kind: RichText.Line.Kind, _ name: String, symbol: String) -> some View {
        icon(name, symbol: symbol, isOn: controller.line.kind == kind) { controller.setLine(kind) }
    }

    private func icon(_ name: String, symbol: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.system(size: 17))
            .buttonStyle(PanelButtonStyle(look: isOn ? .soft : .plain))
    }

    // MARK: - Words

    private var marks: some View {
        HStack(spacing: 6) {
            mark(\.isBold, "Bold", Text("B"), weight: .bold)
            mark(\.isItalic, "Italic", Text("I").italic())
            mark(\.isUnderlined, "Underline", Text("U").underline())
            mark(\.isStruck, "Strikethrough", Text("S").strikethrough())
        }
    }

    private func mark(_ style: WritableKeyPath<RichText.Look, Bool>, _ name: String, _ letter: Text, weight: Font.Weight = .medium) -> some View {
        Button { controller.toggle(style) } label: {
            letter.font(.system(size: 18, weight: weight))
        }
        .buttonStyle(PanelButtonStyle(look: controller.look[keyPath: style] ? .selected : .plain))
        .accessibilityLabel(name)
    }

    private var size: some View {
        PanelRow(label: "Size") {
            HStack(spacing: 0) {
                resize("Smaller text", letter: 14, by: -2)
                Text(textSize, format: .number.precision(.fractionLength(0)))
                    .font(.DS.sans(size: 16, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                    .frame(minWidth: 36)
                    .accessibilityLabel("Text size \(Int(textSize))")
                resize("Larger text", letter: 21, by: 2)
            }
            .background(PanelMetrics.fill, in: .rect(cornerRadius: PanelMetrics.radius))
        }
    }

    private func resize(_ name: String, letter: CGFloat, by amount: Double) -> some View {
        let new = min(max(textSize + amount, 12), 32)
        return Button { controller.set(\.size, to: new == usualSize ? nil : new) } label: {
            Text("A")
                .font(.system(size: letter, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .frame(width: 52, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(new == textSize)
        .opacity(new == textSize ? 0.4 : 1)
        .accessibilityLabel(name)
    }

    private var textSize: Double { controller.look.size ?? usualSize }

    /// How large this kind of line is when no size was picked.
    private var usualSize: Double {
        switch controller.line.kind {
        case .title: 24
        case .heading: 20
        case .subheading: 17
        default: 16
        }
    }

    // MARK: - Font and color

    private var fonts: some View {
        PanelScrollRow(picked: fontId) {
            ForEach(FontRepository.shared.allFonts()) { font in
                let isSelected = (fontId ?? FontRepository.defaultId) == font.id
                Button { setFont(font.id == FontRepository.defaultId ? nil : font.id) } label: {
                    Text(font.displayName)
                        .font(font.font(size: 16))
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                }
                .buttonStyle(PanelButtonStyle(look: isSelected ? .selected : .plain, expands: false))
                .id(font.id)
            }
        }
    }

    private var colors: some View {
        PanelRow(label: "Color") {
            PanelScrollRow(spacing: 0, edges: .trailing, picked: colorId) {
                PanelSwatch(name: "Default", color: .DS.ink, isSelected: colorId == nil) { setColor(nil) }
                ForEach(Self.swatches(including: colorId)) { swatch in
                    PanelSwatch(name: swatch.name, color: swatch.color(), isSelected: colorId == swatch.id) {
                        setColor(swatch.id)
                    }
                    .id(swatch.id)
                }
                PanelSwatch(name: "More colors", color: PanelMetrics.fill, symbol: "ellipsis", isSelected: false) {
                    isPickingColor = true
                }
            }
        }
    }

    private var highlights: some View {
        PanelRow(label: "Highlight") {
            PanelScrollRow(spacing: 0, edges: .trailing) {
                let current = NoteHighlight(id: controller.look.highlightId)
                PanelSwatch(name: "No highlight", color: PanelMetrics.fill, isSquare: true, symbol: "xmark",
                            isSelected: current == nil) { controller.set(\.highlightId, to: nil) }
                ForEach(NoteHighlight.allCases) { highlight in
                    PanelSwatch(name: highlight.name, color: highlight.color, isSquare: true,
                                isSelected: current == highlight) { controller.set(\.highlightId, to: highlight.id) }
                }
            }
        }
    }

    private var allColors: some View {
        NavigationStack {
            TextColorPickerScreen(selectedColorId: Binding(get: { colorId }, set: setColor))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { isPickingColor = false }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    /// Easy to read on a light page and a dark one.
    private static let quickColors = [
        "classic.green", "neutral.clay", "bold.crimson", "classic.purple", "bold.teal", "classic.brown", "bold.slate-blue",
    ]

    private static func swatches(including id: String?) -> [Swatch] {
        let ids = [id].compactMap(\.self).filter { !quickColors.contains($0) } + quickColors
        return ids.compactMap(PaletteRepository.shared.swatch)
    }

    private var fontId: String? { isTitle ? titleStyle?.fontId : controller.look.fontId }
    private var colorId: String? { isTitle ? titleStyle?.colorId : controller.look.colorId }

    private func setFont(_ id: String?) {
        if isTitle { setTitleStyle(TextStyle(fontId: id, colorId: colorId)) } else { controller.set(\.fontId, to: id) }
    }

    private func setColor(_ id: String?) {
        if isTitle { setTitleStyle(TextStyle(fontId: fontId, colorId: id)) } else { controller.set(\.colorId, to: id) }
    }

    private func setTitleStyle(_ style: TextStyle) {
        let new = style.isEmpty ? nil : style
        if new != titleStyle { titleStyle = new }
    }
}
