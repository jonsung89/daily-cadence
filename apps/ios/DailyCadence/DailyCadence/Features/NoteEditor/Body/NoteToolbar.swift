import SwiftUI

/// What's open above the toolbar, in place of the keyboard.
enum NotePanel: Equatable {
    case style, link, background
    /// The photo, by its block's id.
    case photo(UUID)
}

/// The floating bar at the bottom of the note page.
struct NoteToolbar: View {
    let controller: RichTextController
    @Binding var panel: NotePanel?
    let hasTags: Bool
    let onPhotos: () -> Void
    let onTags: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            button("Text style", isOn: panel == .style, action: { panel = .style }) {
                Text("Aa").font(.custom("Inter-Regular", fixedSize: 19).weight(.semibold))
            }
            button("Checkboxes", symbol: "checklist", isOn: controller.line.kind == .check) { setLine(.check) }
            button("Bullet points", symbol: "list.bullet", isOn: controller.line.kind == .bullet) { setLine(.bullet) }
            button("Add photos or videos", symbol: "photo", action: onPhotos)
            button("Link", symbol: "link", isOn: panel == .link) { panel = .link }
            button("Background", symbol: "paintpalette", isOn: panel == .background) { panel = .background }
            button("Tags", isOn: false, action: onTags) {
                Image(systemName: "tag")
                    .overlay(alignment: .topTrailing) {
                        if hasTags {
                            Circle().fill(Color.DS.sageDeep).frame(width: 8, height: 8).offset(x: 4, y: -3)
                        }
                    }
            }
            .accessibilityValue(hasTags ? "Added" : "")
        }
        .padding(.horizontal, 7)
        .frame(height: 60)
        .background(Color.DS.bg2, in: .capsule)
        .overlay { Capsule().strokeBorder(Color.DS.border1.opacity(0.6), lineWidth: 0.5) }
        .dsShadow(.level3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Formatting")
        .readableWidth(520)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func setLine(_ kind: RichText.Line.Kind) {
        controller.resume()
        controller.setLine(kind)
    }

    private func button(_ name: String, symbol: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        button(name, isOn: isOn, action: action) { Image(systemName: symbol) }
    }

    /// The icons don't grow with the text, so holding one shows it large.
    private func button(
        _ name: String, isOn: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> some View
    ) -> some View {
        Button(action: action) {
            icon()
                .font(.system(size: 19))
                .foregroundStyle(Color.DS.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(isOn ? PanelMetrics.fill : .clear, in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            icon()
            Text(name)
        }
    }
}
