import SwiftUI

/// Which text field a styling action targets.
///
/// Defined here (not as a nested type) so both `NoteEditorScreen` (owner of
/// the `@FocusState`) and `StyleToolbar` (the inline picker) can refer to
/// the same enum without an import dance.
///
/// **Phase E.5.18a — `.trailer` case.** Once a note carries inline media,
/// the editor renders a second TextEditor below the attachments strip
/// for "type after the images." `.message` continues to mean the first
/// paragraph (the existing top messageEditor); `.trailer` means the
/// last paragraph (the new trailing editor below the photos). The
/// StyleToolbar treats both as message-style body text.
enum NoteEditorField: Hashable {
    case title
    case message
    case trailer
}

extension NoteEditorField {
    /// True when the field is one of the body-text editors (message or
    /// trailer) — i.e., styling should treat it as "message," not title.
    var isBodyText: Bool {
        self == .message || self == .trailer
    }
}

/// Which expanded panel — if any — is currently visible above the icon bar.
///
/// Hoisted into the editor (rather than owned by the toolbar) so external
/// affordances can drive it: the size slider on the canvas edge is only
/// shown when `expandedPanel == .size`, the editor-level `bg` icon opens
/// the existing `BackgroundPickerView` sheet rather than an inline panel,
/// and so on.
enum StyleToolbarPanel: Hashable {
    case font
    case color
    case size
}

/// The editor actions and expandable text style controls.
struct StyleToolbar: View {
    let activeField: NoteEditorField
    let currentFontId: String?
    let currentColorId: String?
    let onSelectFont: (String?) -> Void
    let onSelectColor: (String?) -> Void
    @Binding var expandedPanel: StyleToolbarPanel?
    let onTapBackground: () -> Void
    let onTapInsertImage: () -> Void
    let onTapChecklist: () -> Void
    let onTapTags: () -> Void
    let hasTags: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let fonts: [NoteFontDefinition]
    private let swatches: [Swatch]
    private let essentialSwatches: [Swatch]

    init(
        activeField: NoteEditorField,
        currentFontId: String?,
        currentColorId: String?,
        onSelectFont: @escaping (String?) -> Void,
        onSelectColor: @escaping (String?) -> Void,
        expandedPanel: Binding<StyleToolbarPanel?>,
        onTapBackground: @escaping () -> Void,
        onTapInsertImage: @escaping () -> Void,
        onTapChecklist: @escaping () -> Void,
        onTapTags: @escaping () -> Void,
        hasTags: Bool = false,
        fontRepository: FontRepository = .shared,
        paletteRepository: PaletteRepository = .shared
    ) {
        self.activeField = activeField
        self.currentFontId = currentFontId
        self.currentColorId = currentColorId
        self.onSelectFont = onSelectFont
        self.onSelectColor = onSelectColor
        self._expandedPanel = expandedPanel
        self.onTapBackground = onTapBackground
        self.onTapInsertImage = onTapInsertImage
        self.onTapChecklist = onTapChecklist
        self.onTapTags = onTapTags
        self.hasTags = hasTags
        self.fonts = fontRepository.allFonts()
        self.swatches = paletteRepository.allSwatches()
        self.essentialSwatches = paletteRepository.essentialSwatches()
    }

    var body: some View {
        // Phase E.5.19 — floating-pill style (Apple Notes / Mail / Reminders
        // iOS 17+ pattern). Each piece (expanded panel + icon bar) is its
        // own glass-backed RoundedRectangle floating above the keyboard
        // with horizontal inset, replacing the prior flush rectangle that
        // visually divided the canvas.
        // The container lets the two pieces of glass blend as the panel opens.
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if let panel = expandedPanel {
                    expandedPanelView(panel)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous))
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                iconBar
                    .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: expandedPanel)
    }

    private var iconBar: some View {
        HStack(spacing: 4) {
            Group {
                plainIcon("photo.badge.plus", label: "Add photo or video", action: onTapInsertImage)
                plainIcon("checklist", label: "Add checklist item", action: onTapChecklist)
                plainIcon(hasTags ? "tag.fill" : "tag", label: "Tags", action: onTapTags)
                textStyleIcon
                plainIcon("paintpalette", label: "Background", action: onTapBackground)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func plainIcon(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Color.DS.ink)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var textStyleIcon: some View {
        let isActive = expandedPanel != nil
        return iconButton(isActive: isActive, action: { expandedPanel = isActive ? nil : .font }) {
            // Show "Aa" rendered in the user's current font so the icon
            // doubles as a live preview of the active choice.
            let def = currentFontId.flatMap { FontRepository.shared.font(id: $0) }
            Text("Aa")
                .font(def?.font(size: 17).weight(.semibold) ?? .system(size: 17, weight: .semibold))
                .foregroundStyle(isActive ? Color.DS.bg2 : Color.DS.ink)
        }
        .accessibilityLabel("Text style")
    }

    /// Generic icon-bar button used for font / color / size.
    /// **Phase E.5.19** — bare on the floating pill's glass surface.
    /// Active state still fills with `ink` so the user can see at a
    /// glance which panel is open; inactive state has no background
    /// chip (the pill itself supplies the visual container — Apple
    /// Notes / Mail floating-toolbar pattern).
    private func iconButton<Content: View>(
        isActive: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            content()
                .frame(width: 44, height: 44)
                .background {
                    if isActive {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.DS.ink)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Expanded panel

    @ViewBuilder
    private func expandedPanelView(_ panel: StyleToolbarPanel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            panelHeader(for: panel)
            Picker("Text style", selection: Binding(get: { panel }, set: { expandedPanel = $0 })) {
                ForEach([StyleToolbarPanel.font, .color, .size], id: \.self) {
                    Text($0.headerLabel).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            switch panel {
            case .font:    fontRow
            case .color:   colorRow
            case .size:    sizeRowHint
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func panelHeader(for panel: StyleToolbarPanel) -> some View {
        HStack(spacing: 6) {
            Text(panel.headerLabel)
                .foregroundStyle(Color.DS.ink)
            Text("·")
                .foregroundStyle(Color.DS.fg2)
            // Size only ever applies to the message.
            Text(activeField.isBodyText || panel == .size ? "Message" : "Title")
                .foregroundStyle(Color.DS.fg2)
        }
        .font(.system(size: 10, weight: .semibold))
        .tracking(1.4)
        .textCase(.uppercase)
        .padding(.horizontal, 16)
    }

    // MARK: - Font row

    private var fontRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                fontChip(
                    label: "Default",
                    font: .system(size: 16, weight: .semibold),
                    isSelected: currentFontId == nil,
                    onTap: { onSelectFont(nil) }
                )
                ForEach(fonts) { def in
                    fontChip(
                        label: def.displayName,
                        font: def.font(size: 16).weight(.semibold),
                        isSelected: currentFontId == def.id,
                        onTap: { onSelectFont(def.id) }
                    )
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func fontChip(
        label: String,
        font: Font,
        isSelected: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            Text(label)
                .font(font)
                .foregroundStyle(isSelected ? Color.DS.bg2 : Color.DS.ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    Capsule(style: .continuous)
                        .fill(isSelected ? Color.DS.ink : Color.DS.bg1)
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.clear : Color.DS.border1,
                            lineWidth: 0.5
                        )
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Color row

    private var colorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                // Default (slash glyph) — clears any per-note color override.
                colorDot(
                    isSelected: currentColorId == nil,
                    fill: nil,
                    accessibilityLabel: "Default color",
                    onTap: { onSelectColor(nil) }
                )
                // Phase E.5.21 — essentials (white + black) shown before
                // the palette swatches so high-contrast picks are always
                // immediately reachable. They're synthetic swatches —
                // resolvable via PaletteRepository.swatch(id:) but not
                // part of any palette tab.
                ForEach(essentialSwatches) { swatch in
                    colorDot(
                        isSelected: currentColorId == swatch.id,
                        fill: swatch.color(),
                        accessibilityLabel: swatch.name,
                        onTap: { onSelectColor(swatch.id) }
                    )
                }
                ForEach(swatches) { swatch in
                    colorDot(
                        isSelected: currentColorId == swatch.id,
                        fill: swatch.color(),
                        accessibilityLabel: swatch.name,
                        onTap: { onSelectColor(swatch.id) }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
        }
    }

    private func colorDot(
        isSelected: Bool,
        fill: Color?,
        accessibilityLabel: String,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            ZStack {
                Circle()
                    .fill(fill ?? Color.DS.bg1)
                    .frame(width: 26, height: 26)
                if fill == nil {
                    Image(systemName: "line.diagonal")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(Color.DS.fg2)
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(
                        isSelected ? Color.DS.ink : Color.DS.border1,
                        lineWidth: isSelected ? 2 : 0.5
                    )
                    .frame(width: 30, height: 30)
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Size hint

    /// The size slider lives on the canvas right edge (Instagram-Story
    /// aesthetic). The expanded panel for `.size` just shows a one-line
    /// hint so users know where the actual control is — the panel itself
    /// only signals "size mode is active" via its presence.
    private var sizeRowHint: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.left.and.right")
                .rotationEffect(.degrees(90))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.DS.fg2)
            Text("Drag the slider on the right to resize.")
                .font(.system(size: 13))
                .foregroundStyle(Color.DS.fg2)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

}

// MARK: - Panel labels

private extension StyleToolbarPanel {
    var headerLabel: String {
        switch self {
        case .font:   return "Font"
        case .color:  return "Color"
        case .size:   return "Size"
        }
    }
}

// MARK: - Previews

private struct StyleToolbarPreviewHarness: View {
    @State private var titleFontId: String? = nil
    @State private var titleColorId: String? = nil
    @State private var field: NoteEditorField = .title
    @State private var expanded: StyleToolbarPanel? = nil

    var body: some View {
        VStack(spacing: 0) {
            Picker("Field", selection: $field) {
                Text("Title").tag(NoteEditorField.title)
                Text("Message").tag(NoteEditorField.message)
            }
            .pickerStyle(.segmented)
            .padding()
            Spacer()
            StyleToolbar(
                activeField: field,
                currentFontId: titleFontId,
                currentColorId: titleColorId,
                onSelectFont: { titleFontId = $0 },
                onSelectColor: { titleColorId = $0 },
                expandedPanel: $expanded,
                onTapBackground: {},
                onTapInsertImage: {},
                onTapChecklist: {},
                onTapTags: {}
            )
        }
        .background(Color.DS.bg1)
    }
}

#Preview("Light") {
    StyleToolbarPreviewHarness()
}

#Preview("Dark") {
    StyleToolbarPreviewHarness()
        .preferredColorScheme(.dark)
}
