import SwiftUI

/// "None" and the drawn designs, in full color.
struct BackgroundDesignGrid: View {
    @Binding var selection: MockNote.Background?

    @ScaledMetric(relativeTo: .footnote) private var minimumWidth: CGFloat = 74

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(minimumWidth, 150)), spacing: 10)], spacing: 12) {
            tile("None", isSelected: selection == nil) { selection = nil } art: {
                Color.DS.bg3.overlay {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                }
            }
            .accessibilityLabel("No background")

            ForEach(NoteDesignLibrary.shared.designs) { design in
                let background = MockNote.Background.color(swatchId: design.id)
                tile(design.name, isSelected: selection == background) { selection = background } art: {
                    NoteDesignArt(design: design)
                }
            }
        }
    }

    private func tile(
        _ name: String, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder art: () -> some View
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 5) {
                art()
                    .frame(height: 104)
                    .clipShape(shape)
                    .overlay {
                        shape.stroke(isSelected ? Color.DS.sageDeep : Color.DS.border1, lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(name)
                    .font(.DS.sans(size: 13))
                    .foregroundStyle(Color.DS.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
