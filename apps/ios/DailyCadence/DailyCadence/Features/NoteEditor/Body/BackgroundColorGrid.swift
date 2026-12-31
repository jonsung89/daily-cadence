import SwiftUI

/// The soft colors, then every other palette.
struct BackgroundColorGrid: View {
    @Binding var selection: MockNote.Background?

    private let columns = [GridItem(.adaptive(minimum: 50), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            grid(NoteDesignLibrary.shared.colors, of: nil)
            ForEach(PaletteRepository.shared.allPalettes()) { palette in
                Text(palette.name)
                    .font(.DS.label)
                    .foregroundStyle(Color.DS.ink)
                    .padding(.top, 6)
                    .accessibilityAddTraits(.isHeader)
                grid(palette.swatches, of: palette.name)
            }
        }
    }

    private func grid(_ swatches: [Swatch], of palette: String?) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(swatches) { swatch in
                let background = MockNote.Background.color(swatchId: swatch.id)
                let isSelected = selection == background
                Button { selection = background } label: {
                    Circle()
                        .fill(swatch.color())
                        .frame(width: 44, height: 44)
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(isSelected ? Color.DS.sageDeep : Color.DS.border2, lineWidth: 2)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                // "Mint" is in several palettes.
                .accessibilityLabel([swatch.name, palette].compactMap(\.self).joined(separator: ", "))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
