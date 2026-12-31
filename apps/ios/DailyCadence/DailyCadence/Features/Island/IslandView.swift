import Combine
import RealityKit
import SwiftUI

/// The island, live. On the full screen, drag to look around and pinch to
/// move closer.
///
/// There's a single 3D view, and it moves between the card on the Goals tab
/// and the full screen. A `RealityView` can't do that: it's rebuilt when it
/// moves, and the new one often stays empty.
struct IslandView: View {
    let stage: IslandStage
    /// Off for a picture that shouldn't take over scrolling.
    var isTouchable = true
    var onTap: (IslandWorld.Tapped) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDragging = false
    @State private var isPinching = false

    private var world: IslandWorld { stage.world }

    var body: some View {
        GeometryReader { space in
            Seat(view: stage.view)
                .contentShape(Rectangle())
                .gesture(drag.simultaneously(with: pinch(in: space.size)), isEnabled: isTouchable)
                .simultaneousGesture(tap(in: space.size), isEnabled: isTouchable)
        }
        .onChange(of: reduceMotion, initial: true) { _, isOn in world.isStill = isOn }
    }

    /// Puts the one view in place and lets go of it again.
    private struct Seat: UIViewRepresentable {
        let view: IslandUIView

        func makeUIView(context: Context) -> IslandSeat {
            let seat = IslandSeat()
            seat.accessibilityElementsHidden = true
            seat.island = view
            view.isUserInteractionEnabled = false
            view.sit(in: seat)
            return seat
        }

        func updateUIView(_ seat: IslandSeat, context: Context) {}

        static func dismantleUIView(_ seat: IslandSeat, coordinator: ()) { seat.island?.leave(seat) }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !isPinching else { return }
                if !isDragging {
                    isDragging = true
                    world.camera.dragBegan()
                }
                world.camera.dragged(by: Float(value.translation.width))
            }
            .onEnded { _ in isDragging = false }
    }

    private func pinch(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if !isPinching {
                    isPinching = true
                    world.camera.pinchBegan()
                }
                world.camera.pinched(by: Float(value.magnification), around: Self.point(value.startLocation, in: size))
            }
            .onEnded { _ in
                isPinching = false
                world.camera.pinchEnded()
            }
    }

    private func tap(in size: CGSize) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            if let tapped = world.tap(at: Self.point(value.location, in: size)) { onTap(tapped) }
        }
    }

    /// A point on screen as -1 to 1 across and up.
    static func point(_ at: CGPoint, in size: CGSize) -> SIMD2<Float> {
        [Float(at.x / max(1, size.width)) * 2 - 1, 1 - Float(at.y / max(1, size.height)) * 2]
    }
}

/// A place the live island can be shown in.
final class IslandSeat: UIView {
    weak var island: IslandUIView?

    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0.frame = bounds }
    }
}

/// The one 3D view. It only draws while it's on screen.
final class IslandUIView: ARView {
    private let world: IslandWorld
    private var updates: (any Cancellable)?
    private var fitted = CGSize.zero
    private var fitting: Task<Void, Never>?
    /// Every place it's wanted, the newest last. Two can overlap while a page
    /// changes its layout, and either one can go away first.
    private var seats: [IslandSeat] = []

    func sit(in seat: IslandSeat) {
        seats.removeAll { $0 === seat }
        seats.append(seat)
        move()
    }

    func leave(_ seat: IslandSeat) {
        seats.removeAll { $0 === seat }
        move()
    }

    private func move() {
        guard let seat = seats.last else { return removeFromSuperview() }
        guard superview !== seat else { return }
        seat.addSubview(self)
        seat.setNeedsLayout()
    }

    init(world: IslandWorld) {
        self.world = world
        super.init(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        environment.background = .color(.clear)
        isOpaque = false
        backgroundColor = .clear
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(world.root)
        scene.addAnchor(anchor)
        updates = scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            guard let self, window != nil else { return }
            world.update(Float(event.deltaTime))
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @available(*, unavailable) required init(frame: CGRect) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // It has no size while it moves between screens.
        guard bounds.width > 1, bounds.height > 1 else { return }
        world.camera.aspect = Float(bounds.width / bounds.height)
        if bounds.size != fitted {
            fitted = bounds.size
            fit()
        }
    }

    /// RealityKit draws at the size from one change ago, so after a phone turns
    /// or a Duo opens, the island is stretched or cropped until the next one.
    /// This gives it that next one, right away and again after the turn.
    private func fit() {
        fitting?.cancel()
        fitting = Task { [weak self] in
            for wait in [0.02, 0.5] {
                try? await Task.sleep(for: .seconds(wait))
                for edge in [CGFloat(-1), 0] {
                    guard let self, !Task.isCancelled else { return }
                    for drawing in subviews {
                        drawing.frame = bounds.insetBy(dx: edge, dy: edge)
                        drawing.layoutIfNeeded()
                    }
                    try? await Task.sleep(for: .seconds(0.02))
                }
            }
        }
    }
}

extension IslandWorld {
    enum Tapped: Equatable {
        case person
        case tree(Int)
        case thing(IslandItem)
    }

    /// What's under a point on screen. Taps don't need to be exact.
    func tap(at point: SIMD2<Float>) -> Tapped? {
        var best: (Tapped, Float)?
        func consider(_ what: Tapped, _ at: Vec3, reach: Float) {
            guard let on = camera.screen(at), let edge = camera.screen(at + camera.entity.orientation.act([reach, 0, 0])) else { return }
            let across = camera.aspect, distance = hypot2((on.x - point.x) * across, on.y - point.y), radius = max(0.05, abs(edge.x - on.x) * across)
            if distance < radius, distance / radius < best?.1 ?? .infinity { best = (what, distance / radius) }
        }
        if let life { consider(.person, life.place + [0, 0.5, 0], reach: 0.35) }
        for (i, plot) in scene.plots.enumerated() where i < IslandGarden.plots.count {
            let at = IslandGarden.plot(i), top = IslandTrees.Tree(grown: IslandTrees.Tree.grown(after: plot.tasks), leaves: "", fruit: "", isBig: i == 0, seed: 0).top
            consider(.tree(i), [at.x, IslandLand.grass + top * 0.6, at.y], reach: max(0.4, top * 0.36))
        }
        let hasLand = scene.shows(.land)
        for item in scene.built.map(\.item) where item != .land && item != .fence && item != .lights {
            consider(.thing(item), item.spot(hasLand: hasLand) + [0, item.info.room > 0 ? 0.35 : 0.6, 0], reach: max(0.4, item.info.room))
        }
        if case .tree(let i)? = best?.0 { nudge("plot\(i)") }
        if case .thing(let item)? = best?.0 { nudge("thing-" + item.rawValue) }
        return best?.0
    }
}
