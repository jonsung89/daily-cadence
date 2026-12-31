import SwiftUI

/// A small picture of a way to lay out photos.
struct PhotoLayoutDrawing: View {
    let layout: MediaPlacement.Layout

    var body: some View {
        Group {
            switch layout {
            case .scroll:
                HStack(spacing: 4) {
                    photo(isFirst: true).frame(width: 26)
                    photo().frame(width: 26)
                    Capsule().fill(Color.DS.sage.opacity(0.5)).frame(width: 2.5, height: 28)
                }
                .frame(height: 34)
            case .grid:
                VStack(spacing: 4) {
                    HStack(spacing: 4) { photo(isFirst: true); photo() }
                    HStack(spacing: 4) { photo(); photo(isFirst: true) }
                }
                .frame(width: 49, height: 46)
            case .wrap:
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        VStack(spacing: 7) { line; line; line }.frame(width: 25)
                        photo(isFirst: true).frame(width: 26, height: 26)
                    }
                    line.frame(width: 56)
                    line.frame(width: 42)
                }
            case .full:
                VStack(spacing: 4) { photo(isFirst: true); photo() }
                    .frame(width: 56, height: 47)
            }
        }
        .accessibilityHidden(true)
    }

    private func photo(isFirst: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Color.DS.sage.opacity(isFirst ? 0.9 : 0.5))
    }

    private var line: some View {
        Capsule().fill(Color.DS.sage.opacity(0.5)).frame(height: 2.5)
    }
}
