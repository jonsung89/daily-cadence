import SwiftUI

/// A note type's icon on a square of its color.
struct NoteTypeIcon: View {
    let symbol: String
    let color: Color
    var foreground = Color.DS.fgOnAccent
    @ScaledMetric private var side: CGFloat

    init(_ type: NoteType, side: CGFloat = 32) {
        self.init(symbol: type.systemImage, color: type.color, side: side)
    }

    init(symbol: String, color: Color, foreground: Color = .DS.fgOnAccent, side: CGFloat = 32) {
        self.symbol = symbol
        self.color = color
        self.foreground = foreground
        _side = ScaledMetric(wrappedValue: side)
    }

    var body: some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .foregroundStyle(foreground)
            .frame(width: side * 0.54, height: side * 0.54)
            .frame(width: side, height: side)
            .background(color, in: .rect(cornerRadius: side * 0.31))
            .accessibilityHidden(true)
    }
}
