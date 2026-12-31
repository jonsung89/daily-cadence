import SwiftUI

/// Designs, colors and the user's own photo.
struct BackgroundPanel: View {
    @Binding var selection: MockNote.Background?
    /// Same value, for the many small steps of the fade slider.
    let fading: Binding<MockNote.Background?>
    /// `true` when a photo starts loading, `false` when it's done.
    let onLoading: (Bool) -> Void
    let onClose: () -> Void

    private enum Tab: String, CaseIterable {
        case designs = "Designs"
        case colors = "Colors"
        case photo = "My photo"
    }

    @State private var tab: Tab
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(
        selection: Binding<MockNote.Background?>,
        fading: Binding<MockNote.Background?>? = nil,
        onLoading: @escaping (Bool) -> Void = { _ in },
        onClose: @escaping () -> Void
    ) {
        _selection = selection
        self.fading = fading ?? selection
        self.onLoading = onLoading
        self.onClose = onClose
        let tab: Tab = switch NoteBackgroundStyle(selection.wrappedValue) {
        case .none, .design: .designs
        case .color: .colors
        case .image: .photo
        }
        _tab = State(initialValue: tab)
    }

    var body: some View {
        NotePanelCard(title: "Background", scrolls: false, onClose: onClose) {
            tabs
            ScrollView {
                Group {
                    switch tab {
                    case .designs: BackgroundDesignGrid(selection: $selection)
                    case .colors: BackgroundColorGrid(selection: $selection)
                    case .photo: BackgroundPhotoTab(selection: $selection, fading: fading, onLoading: onLoading)
                    }
                }
                // Room for the selection rings.
                .padding(.vertical, 4)
                .padding(.horizontal, 18)
            }
            .padding(.horizontal, -18)
            // One height for every tab, so the page behind stays put.
            .frame(height: verticalSizeClass == .compact ? 130 : 290)
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { item in
                let isSelected = tab == item
                Button { tab = item } label: {
                    Text(item.rawValue)
                        .font(.DS.sans(size: 15, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(isSelected ? Color.DS.fgOnAccent : Color.DS.ink)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected ? Color.DS.sageDeep : .clear, in: RoundedRectangle(cornerRadius: Radius.lg))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .background(Color.DS.bg3, in: RoundedRectangle(cornerRadius: Radius.lg))
    }
}

#Preview {
    @Previewable @State var selection: MockNote.Background? = .color(swatchId: "design.flowers")
    NoteBackgroundView(background: selection, type: .activity)
        .ignoresSafeArea()
        .safeAreaInset(edge: .bottom) { BackgroundPanel(selection: $selection, onClose: {}) }
}
