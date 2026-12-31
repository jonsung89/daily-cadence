import SwiftUI

/// The sheet of controls at the bottom of the note page, in place of the
/// toolbar. As tall as what's in it, up to a share of the page so the note
/// stays in view. Past that it scrolls.
struct NotePanelCard<Content: View>: View {
    let title: String
    /// Off for a panel that keeps its own scrolling, under tabs that stay put.
    let scrolls: Bool
    let onClose: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notePageHeight) private var pageHeight

    init(title: String, scrolls: Bool = true, onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.scrolls = scrolls
        self.onClose = onClose
        self.content = content()
    }

    var body: some View {
        // A phone on its side has little height, so the panel takes more of it.
        CappedHeight(most: max(pageHeight * 0.62, min(pageHeight * 0.85, 320))) {
            VStack(spacing: 0) {
                header
                if scrolls {
                    ScrollView(.vertical) { inset }
                        .scrollBounceBehavior(.basedOnSize)
                } else {
                    inset
                }
            }
            .readableWidth()
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous)
                .fill(Color.DS.bg2)
                .shadow(color: .black.opacity(0.14), radius: 20, y: -4)
                .ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onClose)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private var inset: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PanelMetrics.margin)
            // Room for the ring around a picked item.
            .padding(.top, 4)
            .padding(.bottom, scrolls ? 14 : 0)
    }

    private var header: some View {
        HStack {
            Text(title)
                .font(.DS.sans(size: 18, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                    .frame(width: 44, height: 44)
                    .background(PanelMetrics.fill, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, PanelMetrics.margin)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }
}

extension EnvironmentValues {
    /// How tall the note page is, so a panel can leave some of it in view.
    @Entry var notePageHeight: CGFloat = 800
}

/// Gives its one child the height it wants, up to a limit.
private struct CappedHeight: Layout {
    let most: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let wanted = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? wanted.width, height: min(wanted.height, most))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
