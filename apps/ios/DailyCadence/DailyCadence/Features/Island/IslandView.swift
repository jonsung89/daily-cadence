import Combine
import RealityKit
import SwiftUI

/// The island, live. On the full screen it moves like a map. See
/// `IslandHands`.
///
/// There's a single 3D view, and it moves between the card on the Goals tab
/// and the full screen. A `RealityView` can't do that: it's rebuilt when it
/// moves, and the new one often stays empty.
struct IslandView: View {
    let stage: IslandStage
    /// Off for a picture that shouldn't take over scrolling.
    var isTouchable = true
    var onlyTurns = false
    var onTap: (IslandWorld.Tapped) -> Void = { _ in }
    /// Moved by hand.
    var onMove: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Seat(view: stage.view, world: stage.world, isTouchable: isTouchable, onlyTurns: onlyTurns, onTap: onTap, onMove: onMove)
            .onChange(of: reduceMotion, initial: true) { _, isOn in stage.world.isStill = isOn }
    }

    /// Puts the one view in place and lets go of it again.
    private struct Seat: UIViewRepresentable {
        let view: IslandUIView
        let world: IslandWorld
        let isTouchable: Bool
        let onlyTurns: Bool
        let onTap: (IslandWorld.Tapped) -> Void
        let onMove: () -> Void

        func makeUIView(context: Context) -> IslandSeat {
            let seat = IslandSeat()
            seat.accessibilityElementsHidden = true
            seat.island = view
            seat.isMultipleTouchEnabled = true
            seat.isUserInteractionEnabled = isTouchable
            if isTouchable { seat.hands = IslandHands(camera: world.camera) }
            view.isUserInteractionEnabled = false
            view.sit(in: seat)
            return seat
        }

        func updateUIView(_ seat: IslandSeat, context: Context) {
            seat.hands?.onlyTurns = onlyTurns
            seat.hands?.onMove = onMove
            seat.hands?.onTap = { [world, onTap] point in
                if let tapped = world.tap(at: point) { onTap(tapped) }
            }
        }

        static func dismantleUIView(_ seat: IslandSeat, coordinator: ()) {
            // A finger that's still down doesn't move the card's picture.
            seat.hands = nil
            seat.island?.leave(seat)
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
    var hands: IslandHands? { didSet { touches.hands = hands } }
    private lazy var touches = {
        let touches = IslandTouches()
        addGestureRecognizer(touches)
        return touches
    }()

    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0.frame = bounds }
        hands?.size = bounds.size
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
        for (i, plot) in scene.plots.enumerated() where i < IslandGarden.plots.count || plot.isChallenge {
            let at = IslandGarden.plot(i), top = IslandTrees.Tree(grown: IslandTrees.Tree.grown(after: plot.tasks), leaves: "", fruit: "", isBig: i == 0, seed: 0).top
            consider(.tree(i), [at.x, IslandLand.grass + IslandLand.rise(at.x, at.y) + top * (i < IslandGarden.plots.count ? 0.6 : 0.25), at.y], reach: max(0.4, top * 0.36))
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

/// Passes fingers on to `IslandHands`, and claims them as soon as they're down.
private final class IslandTouches: UIGestureRecognizer {
    var hands: IslandHands?
    /// The first two fingers, in the order they came. More are left out.
    private var fingers: [UITouch] = []
    private var points: [CGPoint] { fingers.map { $0.location(in: view) } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let new = touches.prefix(2 - fingers.count)
        touches.subtracting(new).forEach { ignore($0, for: event) }
        guard let time = new.first?.timestamp else { return }
        state = fingers.isEmpty ? .began : .changed
        fingers += new
        hands?.changed(to: points, at: time)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let time = touches.first?.timestamp else { return }
        state = .changed
        hands?.moved(to: points, at: time)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let time = touches.first?.timestamp else { return }
        fingers.removeAll(where: touches.contains)
        hands?.changed(to: points, at: time)
        state = fingers.isEmpty ? .ended : .changed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }

    /// The zoom that opened the full screen keeps listening for a pinch or a
    /// swipe to close it, or a sheet over it. This never fails, so it never can.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        guard let view, let parent = other.view else { return false }
        return view.isDescendant(of: parent)
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    /// Also when the system stopped it halfway.
    override func reset() {
        super.reset()
        guard !fingers.isEmpty else { return }
        fingers = []
        hands?.changed(to: [], at: 0, isCancelled: true)
    }
}
