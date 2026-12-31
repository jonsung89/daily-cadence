import SwiftUI

/// The photos of a group in a row, to put in another order: hold and drag one,
/// or move the picked one with the buttons.
struct PhotoReorderRow: View {
    let blocks: [TextBlock]
    let picked: UUID
    let onMove: (UUID, Int) -> Void
    let onDone: () -> Void

    @State private var drag: Drag?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Drag: Equatable {
        var id: UUID
        var from: Int
        var to: Int
        var distance: CGFloat
    }

    private static let side: CGFloat = 72
    private static let step: CGFloat = side + 8

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hold and drag a photo, or move the picked one.")
                .font(.DS.small)
                .foregroundStyle(PanelMetrics.label)
            PanelScrollRow(spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    if let payload = block.media { thumbnail(payload, id: block.id, at: index) }
                }
            }
            HStack(spacing: 8) {
                moveButton("Move earlier", symbol: "arrow.left", by: -1)
                moveButton("Move later", symbol: "arrow.right", by: 1)
            }
            Button(action: onDone) {
                Text("Done").font(.DS.sans(size: 15, weight: .semibold))
            }
            .buttonStyle(PanelButtonStyle(minHeight: 48))
        }
    }

    private func thumbnail(_ payload: MediaPayload, id: UUID, at index: Int) -> some View {
        let isDragged = drag?.id == id
        return MediaPoster(payload: payload)
            .frame(width: Self.side, height: Self.side)
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                if id == picked {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.DS.sageDeep, lineWidth: 3)
                }
            }
            .scaleEffect(isDragged ? 1.06 : 1)
            .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: 8, y: 3)
            .offset(x: offset(of: id, at: index))
            .zIndex(isDragged ? 1 : 0)
            .gesture(HoldAndDrag { phase in dragged(id, from: index, phase) })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MediaGroupView.label(for: payload, at: index, of: blocks.count))
            .accessibilityAddTraits(id == picked ? [.isImage, .isSelected] : .isImage)
            .accessibilityActions {
                if index > 0 { Button("Move earlier") { onMove(id, index - 1) } }
                if index < blocks.count - 1 { Button("Move later") { onMove(id, index + 1) } }
            }
    }

    private func moveButton(_ name: String, symbol: String, by amount: Int) -> some View {
        let place = (blocks.firstIndex { $0.id == picked } ?? 0) + amount
        return Button { onMove(picked, place) } label: {
            Label(name, systemImage: symbol)
                .font(.DS.sans(size: 14, weight: .medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
        }
        .buttonStyle(PanelButtonStyle(minHeight: 48))
        .disabled(!blocks.indices.contains(place))
    }

    // MARK: - Dragging

    private func dragged(_ id: UUID, from index: Int, _ phase: HoldAndDrag.Phase) {
        let animation: Animation? = reduceMotion ? nil : .snappy(duration: 0.2)
        switch phase {
        case .moved(let distance):
            let to = min(max(index + Int((distance / Self.step).rounded()), 0), blocks.count - 1)
            withAnimation(drag?.to == to ? nil : animation) {
                drag = Drag(id: id, from: index, to: to, distance: distance)
            }
        case .ended:
            guard let drag else { return }
            withAnimation(animation) {
                self.drag = nil
                if drag.to != drag.from { onMove(id, drag.to) }
            }
        case .cancelled:
            withAnimation(animation) { drag = nil }
        }
    }

    /// The others make room for the one that's being dragged.
    private func offset(of id: UUID, at index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if drag.id == id { return drag.distance }
        if index > drag.from, index <= drag.to { return -Self.step }
        if index < drag.from, index >= drag.to { return Self.step }
        return 0
    }
}

/// A drag that starts after holding still, so a quick swipe still scrolls the
/// row. SwiftUI's own long press and drag in sequence gets in the way of that.
private struct HoldAndDrag: UIGestureRecognizerRepresentable {
    enum Phase { case moved(CGFloat), ended, cancelled }

    let onChange: (Phase) -> Void

    final class Coordinator { var start: CGFloat = 0 }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.25
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // In the window: the photo itself moves along with the finger.
        let x = recognizer.location(in: nil).x
        switch recognizer.state {
        case .began:
            context.coordinator.start = x
            onChange(.moved(0))
        case .changed: onChange(.moved(x - context.coordinator.start))
        case .ended: onChange(.ended)
        case .cancelled, .failed: onChange(.cancelled)
        default: break
        }
    }
}
