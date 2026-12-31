import UIKit

/// Turns fingers into camera moves, like a map: one finger moves the island,
/// a pinch zooms, and two fingers swiped or twisted turn it. Two fingers up or
/// down tilt it.
@MainActor
final class IslandHands {
    /// What two fingers are doing. Decided once they've moved a little, so a
    /// swipe doesn't zoom and a pinch doesn't swing the island around.
    enum Pair { case undecided, swipe, pinch }

    private let camera: IslandCamera
    var size = CGSize(width: 1, height: 1)
    /// Someone is being dressed, so they're turned around but stay in view.
    var onlyTurns = false
    /// The camera isn't where the app put it anymore.
    var onMove: () -> Void = {}
    var onTap: (SIMD2<Float>) -> Void = { _ in }

    private(set) var pair = Pair.undecided
    private var start: [CGPoint] = [], last: [CGPoint] = []
    private var isPanning = false, canTap = false, isTurning = false
    private var twisted: CGFloat = 0
    private var began: TimeInterval = 0, moved: TimeInterval = 0
    private var speed = SIMD2<Float>.zero

    init(camera: IslandCamera) { self.camera = camera }

    /// A finger came down or went up. `points` are the ones still there. When
    /// the system took the touch away, it's no tap or flick.
    func changed(to points: [CGPoint], at time: TimeInterval, isCancelled: Bool = false) {
        if last.isEmpty, !points.isEmpty {
            (canTap, began) = (points.count == 1, time)
            camera.stop()
        } else if points.isEmpty, !isCancelled {
            if canTap, !isPanning, time - began < 0.4, let at = last.first { onTap(IslandView.point(at, in: size)) }
            // Let go while moving, not after holding still.
            if isPanning, !onlyTurns, time - moved < 0.06 { camera.glide(speed) }
        }
        if points.count > 1 { canTap = false }
        // One finger left over from a pinch carries on moving the island.
        isPanning = points.count == 1 && !last.isEmpty && !canTap
        (start, last, pair) = (points, points, .undecided)
        (isTurning, twisted, speed, moved) = (false, 0, .zero, time)
    }

    func moved(to points: [CGPoint], at time: TimeInterval) {
        guard points.count == last.count, let first = points.first else { return }
        if onlyTurns {
            if !isPanning { isPanning = abs(first.x - start[0].x) > 8 } else { camera.turn(by: Float(last[0].x - first.x) * 0.006) }
            if isPanning { canTap = false }
            last = points
            return
        }
        if points.count == 1 { one(points[0], at: time) } else if points.count == 2 { two(points) }
    }

    private func one(_ point: CGPoint, at time: TimeInterval) {
        if !isPanning {
            guard hypot(point.x - start[0].x, point.y - start[0].y) > 8 else { return }
            (isPanning, canTap) = (true, false)
            (last, moved) = ([point], time)
            take()
            return
        }
        let from = IslandView.point(last[0], in: size), to = IslandView.point(point, in: size)
        take()
        camera.pan(from: from, to: to)
        let now = (to - from) / Float(max(0.004, time - moved))
        speed += (now - speed) * 0.4
        (last, moved) = ([point], time)
    }

    private func two(_ points: [CGPoint]) {
        if pair == .undecided {
            pair = Self.pair(from: start, to: points)
            guard pair != .undecided else { return }
            last = points
        }
        let was = Self.shape(last), now = Self.shape(points)
        if pair == .swipe {
            camera.turn(by: Float(was.middle.x - now.middle.x) * 0.006)
            // Turning goes around the person it's staying with.
            if camera.following == nil {
                take()
                camera.tilt(by: Float(now.middle.y - was.middle.y) * 0.004)
            }
        } else {
            take()
            let twist = remainder(now.angle - was.angle, 2 * .pi)
            twisted += twist
            // Fingers always turn a little while they pinch.
            if abs(twisted) > 0.15 { isTurning = true }
            camera.pinch(
                by: Float(now.spread / was.spread), twist: isTurning ? Float(twist) : 0,
                from: IslandView.point(was.middle, in: size), to: IslandView.point(now.middle, in: size)
            )
        }
        last = points
    }

    private func take() {
        camera.take()
        onMove()
    }

    static func pair(from start: [CGPoint], to now: [CGPoint]) -> Pair {
        let a = shape(start), b = shape(now)
        let together = hypot(b.middle.x - a.middle.x, b.middle.y - a.middle.y)
        let apart = abs(b.spread - a.spread), around = abs(remainder(b.angle - a.angle, 2 * .pi)) * a.spread / 2
        guard max(together, apart, around) > 10 else { return .undecided }
        return together > max(apart, around) * 1.2 ? .swipe : .pinch
    }

    private static func shape(_ points: [CGPoint]) -> (middle: CGPoint, spread: CGFloat, angle: CGFloat) {
        let (a, b) = (points[0], points[1])
        return (CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), max(1, hypot(b.x - a.x, b.y - a.y)), atan2(b.y - a.y, b.x - a.x))
    }
}
