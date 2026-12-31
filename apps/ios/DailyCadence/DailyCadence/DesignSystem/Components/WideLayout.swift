import SwiftUI

/// How pages use a wide space.
enum WideLayout {
    /// The widest a page of text or cards gets before it's hard to read.
    static let readable: CGFloat = 680

    /// A panel that floats over the right side of the island.
    static let panel: CGFloat = 400
    /// How much of a space that panel and the gap around it cover.
    static func panelShare(of width: CGFloat) -> Float { Float((panel + 24) / max(width, panel + 24)) }

    /// Room for two parts side by side: an open iPhone Duo, an iPad, or an
    /// iPhone on its side. An open Duo held upright is narrower than this and
    /// keeps the phone's layout, only roomier.
    static func hasRoomForTwo(_ width: CGFloat) -> Bool { width >= 700 }
}

extension View {
    /// Makes this a panel floating over the right side of the island.
    func islandPanel() -> some View {
        background(Color.DS.bg1)
            .clipShape(.rect(cornerRadius: 28))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 4)
            .frame(width: WideLayout.panel)
            .padding(12)
    }

    /// Stops a page from stretching across a wide screen, and centers it.
    func readableWidth(_ width: CGFloat = WideLayout.readable) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// Keeps `isWide` right as the space changes, such as when a phone opens.
    func tracksWide(_ isWide: Binding<Bool>) -> some View {
        onGeometryChange(for: Bool.self) { WideLayout.hasRoomForTwo($0.size.width) } action: { isWide.wrappedValue = $0 }
    }
}
