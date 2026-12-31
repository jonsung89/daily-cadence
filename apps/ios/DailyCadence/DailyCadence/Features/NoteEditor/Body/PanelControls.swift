import SwiftUI

enum PanelMetrics {
    static let margin: CGFloat = 18
    static let radius: CGFloat = 14
    /// Behind buttons and fields. Reads well on the panel in light and dark.
    static let fill = Color.DS.ink.opacity(0.08)
    static let label = Color.DS.ink.opacity(0.68)
}

/// A rounded button in a panel. `soft` is for choices that can be off
/// altogether, like a list.
struct PanelButtonStyle: ButtonStyle {
    enum Look { case plain, selected, soft }

    var look = Look.plain
    var minHeight: CGFloat = 44
    var expands = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(look == .selected ? Color.DS.fgOnAccent : Color.DS.ink)
            .frame(minWidth: 44, maxWidth: expands ? .infinity : nil, minHeight: minHeight)
            .background(background, in: .rect(cornerRadius: PanelMetrics.radius))
            .contentShape(.rect(cornerRadius: PanelMetrics.radius))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .accessibilityAddTraits(look == .plain ? [] : .isSelected)
    }

    private var background: Color {
        switch look {
        case .plain: PanelMetrics.fill
        case .selected: .DS.sageDeep
        case .soft: .DS.sage.opacity(0.3)
        }
    }
}

/// A named setting. The name goes above it when the text is large.
struct PanelRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = 72

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            Text(label)
                .font(.DS.small)
                .foregroundStyle(PanelMetrics.label)
                .frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                .accessibilityHidden(true)
            content
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Choices that scroll sideways, out to the panel's edges.
struct PanelScrollRow<Content: View>: View {
    var spacing: CGFloat = 6
    /// Beside a label it only runs out on the trailing side.
    var edges: Edge.Set = .horizontal
    /// The id of the picked one, to have it in view from the start.
    var picked: String?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: spacing) { content }
            }
            // It can only scroll once it knows how wide its content is.
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.width > 0 && $0.containerSize.width > 0 } action: { _, isReady in
                if isReady, let picked { proxy.scrollTo(picked, anchor: .center) }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(edges, PanelMetrics.margin, for: .scrollContent)
        .padding(edges, -PanelMetrics.margin)
    }
}

/// One of a few, side by side.
struct PanelSegments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    let selection: Value
    let onPick: (Value) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { onPick(option.value) } label: {
                    Text(option.title)
                        .font(.DS.sans(size: 15, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(isSelected ? Color.DS.fgOnAccent : Color.DS.ink)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected ? Color.DS.sageDeep : .clear, in: .rect(cornerRadius: PanelMetrics.radius))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .background(PanelMetrics.fill, in: .rect(cornerRadius: PanelMetrics.radius))
    }
}

/// A color to pick, round for text and square for a highlight.
struct PanelSwatch: View {
    let name: String
    let color: Color
    var isSquare = false
    var symbol: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isSquare ? 9 : 14, style: isSquare ? .continuous : .circular)
        Button(action: action) {
            shape
                .fill(color)
                .strokeBorder(Color.DS.ink.opacity(0.12), lineWidth: 0.5)
                .overlay {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.DS.ink)
                    }
                }
                .frame(width: 28, height: 28)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: isSquare ? 13 : 18, style: isSquare ? .continuous : .circular)
                            .strokeBorder(Color.DS.sageDeep, lineWidth: 2.5)
                            .padding(-4)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
