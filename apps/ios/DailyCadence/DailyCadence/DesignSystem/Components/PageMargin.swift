import SwiftUI

/// The space iOS keeps beside a page's title and bar buttons: 16 on most
/// iPhones, 20 on the larger ones. Pages use the same, so everything lines up.
extension EnvironmentValues {
    @Entry var pageMargin: CGFloat = 16
}

extension View {
    func pagePadding(_ edges: Edge.Set = .horizontal) -> some View { modifier(PagePadding(edges: edges)) }

    /// Finds the margin for every page inside.
    func readsPageMargin() -> some View { modifier(ReadsPageMargin()) }
}

private struct PagePadding: ViewModifier {
    @Environment(\.pageMargin) private var margin
    let edges: Edge.Set

    func body(content: Content) -> some View { content.padding(edges, margin) }
}

private struct ReadsPageMargin: ViewModifier {
    @State private var margin: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .environment(\.pageMargin, margin)
            .background { Reader(margin: $margin).allowsHitTesting(false).accessibilityHidden(true) }
    }

    private struct Reader: UIViewControllerRepresentable {
        @Binding var margin: CGFloat

        func makeUIViewController(context: Context) -> Controller { Controller { margin = $0 } }
        func updateUIViewController(_ controller: Controller, context: Context) {}
    }

    private final class Controller: UIViewController {
        private let onChange: (CGFloat) -> Void
        private var last: CGFloat = 16

        init(onChange: @escaping (CGFloat) -> Void) {
            self.onChange = onChange
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let margin = systemMinimumLayoutMargins.leading
            guard margin > 0, margin != last else { return }
            last = margin
            // Not while SwiftUI is still laying out.
            Task { onChange(margin) }
        }
    }
}
