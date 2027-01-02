import SwiftUI

/// The brand plant, drawing itself over the app when it starts from scratch.
/// Coming back to an app that's still in memory doesn't show it.
///
/// It stays for `shortest`, or until the app knows who's signed in when that
/// takes longer. The app loads underneath in the meantime. Someone who's
/// signed out goes straight to the sign-in page, which has its own plant.
struct OpeningPlant: ViewModifier {
    static let shortest: TimeInterval = 0.7

    /// For the whole process, so a second window on iPad doesn't play it again.
    private static var hasPlayed = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var isShowing = !hasPlayed && !DevFlags.isUnitTesting

    func body(content: Content) -> some View {
        content.overlay {
            if isShowing {
                // iOS can start the app in the background, where nobody sees it.
                GrowingPlant(isPaused: scenePhase != .active) { shown in
                    Self.hasPlayed = true
                    let auth = AuthStore.shared
                    guard Self.isDone(after: shown, isReady: auth.isReady, isSignedIn: auth.currentUserId != nil) else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { isShowing = false }
                }
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
    }

    static func isDone(after shown: TimeInterval, isReady: Bool, isSignedIn: Bool) -> Bool {
        isReady && (!isSignedIn || shown >= shortest)
    }
}

/// The stem is drawn from the ground up, the leaves open, and then it sways.
/// With Reduce Motion it's simply there.
private struct GrowingPlant: View {
    let isPaused: Bool
    /// Called on every frame with the seconds shown so far.
    let onFrame: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: TimeInterval = 0

    // `PlantSprout`'s numbers, one unit tall, with the foot of the stem at zero.
    private static let stem = Curve(.zero, CGPoint(x: 0.147, y: -0.5), CGPoint(x: 0.044, y: -0.88))
    private static let leaves = [
        Leaf(base: CGPoint(x: 0, y: -0.38), outer: CGPoint(x: -0.147, y: -0.58), tip: CGPoint(x: -0.249, y: -0.52), inner: CGPoint(x: -0.073, y: -0.38), opens: 0.16),
        Leaf(base: CGPoint(x: 0.037, y: -0.64), outer: CGPoint(x: 0.176, y: -0.82), tip: CGPoint(x: 0.235, y: -0.78), inner: CGPoint(x: 0.117, y: -0.64), opens: 0.28),
    ]

    var body: some View {
        ZStack {
            Color.DS.bg1
            TimelineView(.animation(paused: isPaused)) { timeline in
                Canvas { context, size in draw(&context, size, reduceMotion ? 10 : shown - 0.1) }
                    .onChange(of: timeline.date) { last, now in
                        // Building the first screen holds up a few frames. The
                        // drawing waits for them instead of jumping ahead, and
                        // starts a moment late so they come before the first line.
                        shown += min(now.timeIntervalSince(last), 1 / 30)
                        onFrame(shown)
                    }
            }
            .frame(width: 104, height: 104)
        }
        .ignoresSafeArea()
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ time: TimeInterval) {
        let unit = size.height, line = Color.DS.sageDeep
        func pen(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        let breeze = reduceMotion ? 0 : smooth((time - 0.5) / 1)
        context.translateBy(x: size.width / 2, y: size.height * 0.94)

        var ground = Path()
        ground.move(to: CGPoint(x: -0.44 * unit, y: 0.015 * unit))
        ground.addQuadCurve(to: CGPoint(x: 0, y: 0.01 * unit), control: CGPoint(x: -0.2 * unit, y: -0.06 * unit))
        ground.addQuadCurve(to: CGPoint(x: 0.46 * unit, y: 0), control: CGPoint(x: 0.2 * unit, y: 0.07 * unit))
        context.stroke(ground.trimmedPath(from: 0, to: min(1, max(0, time / 0.35))), with: .color(line.opacity(0.55)), style: pen(1.5))

        // The top bends more than the foot.
        let sway = sin(time * 2.1) * 0.035 * breeze
        func bend(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x + sway * point.y * point.y) * unit, y: point.y * unit) }
        var stem = Path()
        stem.move(to: bend(Self.stem.from))
        stem.addQuadCurve(to: bend(Self.stem.to), control: bend(Self.stem.control))
        context.stroke(stem.trimmedPath(from: 0, to: min(1, max(0, time / 0.35))), with: .color(line), style: pen(2))

        for (index, leaf) in Self.leaves.enumerated() where time > leaf.opens {
            let open = pop((time - leaf.opens) / 0.3), root = bend(leaf.base)
            let turn = CGAffineTransform(translationX: root.x, y: root.y)
                .rotated(by: sin(time * 2.1 + 1 + Double(index)) * 0.05 * breeze)
                .scaledBy(x: open * unit, y: open * unit)
                .translatedBy(x: -leaf.base.x, y: -leaf.base.y)
            let shape = leaf.path.applying(turn)
            context.fill(shape, with: .color(Color.DS.sageSoft))
            context.stroke(shape, with: .color(line), style: pen(1.8))
        }
    }

    private func smooth(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        return x * x * (3 - 2 * x)
    }

    /// Goes a little past 1 and settles.
    private func pop(_ x: Double) -> Double {
        let x = min(1, max(0, x)) - 1
        return 1 + 2.2 * x * x * x + 1.2 * x * x
    }

    private struct Curve {
        let from, control, to: CGPoint
        init(_ from: CGPoint, _ control: CGPoint, _ to: CGPoint) { (self.from, self.control, self.to) = (from, control, to) }
    }

    private struct Leaf {
        let base, outer, tip, inner: CGPoint
        /// Seconds in.
        let opens: TimeInterval

        var path: Path {
            Path { path in
                path.move(to: base)
                path.addQuadCurve(to: tip, control: outer)
                path.addQuadCurve(to: base, control: inner)
                path.closeSubpath()
            }
        }
    }
}
