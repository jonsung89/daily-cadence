import RealityKit
import simd

/// Where the island is seen from. It eases between set views, and hands can
/// move, turn, tilt and zoom it (see `IslandHands`).
@MainActor
final class IslandCamera {
    struct View: Equatable {
        /// How far around, how far up, what it looks at, and how much of the
        /// island should fit across and up.
        var yaw: Float, pitch: Float
        var target: Vec3
        var wide: Float, tall: Float
    }

    let entity = Entity()
    /// Width over height of the space it's shown in.
    var aspect: Float = 0.5
    /// How much of the bottom is behind a sheet, 0 to 1. The view moves up to
    /// stay in what's left.
    var covered: Float = 0
    /// How much of the right side is behind a panel, on a wide screen.
    var coveredSide: Float = 0
    private var hidden: Float = 0, hiddenSide: Float = 0
    private(set) var view = View.home
    private var shown = View.home
    private var turn: Float = 0
    private(set) var zoom: Float = 1
    private var zoomTo: Float = 1
    private var slide = Vec3.zero, slideTo = Vec3.zero
    /// Someone to stay with, and how much closer to be.
    private(set) var following: (() -> (Vec3, Float))?
    private var tilt: Float = 0, tiltTo: Float = 0
    /// Moved by hand, so it stays put until the app moves it again.
    private(set) var isTaken = false
    /// The slow drift from side to side.
    private var sway: Float = 0
    /// How fast it still moves after letting go, in screens a second.
    private var gliding = SIMD2<Float>.zero
    private static let field: Float = 26

    init() {
        var camera = PerspectiveCameraComponent()
        camera.near = 0.5
        camera.far = 260
        camera.fieldOfViewInDegrees = Self.field
        camera.fieldOfViewOrientation = .vertical
        entity.components.set(camera)
    }

    func look(_ view: View, animated: Bool = true) {
        self.view = view
        following = nil
        release()
        // The short way back, however often it was turned around.
        turn = remainder(turn, 2 * .pi)
        (zoomTo, slideTo, turnTo, tiltTo) = (1, .zero, 0, 0)
        if !animated {
            shown = view
            (zoom, slide, turn, tilt, sway) = (1, .zero, 0, 0, 0)
            (hidden, hiddenSide) = (covered, coveredSide)
            aim()
        }
    }

    /// Goes to someone and stays with them, from the side it's seen from now.
    func follow(_ someone: @escaping () -> (Vec3, Float)) {
        release()
        following = someone
    }

    private func release() { (isTaken, gliding) = (false, .zero) }

    private var turnTo: Float = 0

    // MARK: Hands

    /// Stops where it is, for hands to take over.
    func take() {
        guard !isTaken else { return }
        isTaken = true
        following = nil
        view = shown
        (zoomTo, slideTo, turnTo, tiltTo) = (zoom, slide, turn, tilt)
    }

    func stop() { gliding = .zero }
    func glide(_ speed: SIMD2<Float>) { gliding = simd_clamp(speed, [-4, -4], [4, 4]) }

    /// Moves the island along with a finger. Points are -1 to 1 across and up.
    func pan(from: SIMD2<Float>, to: SIMD2<Float>) {
        let far = distance / zoom
        if let before = ground(under: from), let after = ground(under: to),
           max(simd_distance(before, entity.position), simd_distance(after, entity.position)) < far * 1.8 {
            shift(before - after)
        } else {
            // In the sky or near the horizon, where a little is a long way.
            let half = far * tan(Self.field * .pi / 360), yaw = shown.yaw + turn + sway, pitch = shown.pitch + tilt
            let by = from - to, right = Vec3(cos(yaw), 0, -sin(yaw)), ahead = Vec3(-sin(yaw), 0, -cos(yaw))
            shift(right * by.x * half * aspect + ahead * by.y * half / max(0.3, sin(pitch)))
        }
    }

    func turn(by angle: Float) {
        turn += angle
        turnTo = turn
        aim()
    }

    /// From almost level to almost straight down.
    func tilt(by angle: Float) {
        tilt = clamp(shown.pitch + tilt + angle, 0.12, 1.25) - shown.pitch
        tiltTo = tilt
        aim()
    }

    /// Zooms and turns around the spot under the fingers, which stays there.
    func pinch(by scale: Float, twist: Float, from: SIMD2<Float>, to: SIMD2<Float>) {
        let before = ground(under: from)
        zoom = limited(zoom * scale)
        turn += twist
        (zoomTo, turnTo) = (zoom, turn)
        aim()
        if let before, let after = ground(under: to) { shift(simd_clamp(before - after, Vec3(repeating: -3), Vec3(repeating: 3))) }
    }

    private func shift(_ by: Vec3) {
        let at = shown.target + slide + by
        slide = [clamp(at.x, -10, 11) - shown.target.x, slide.y, clamp(at.z, -8, 7) - shown.target.z]
        slideTo = slide
        aim()
    }

    /// Between right up close and the whole island, whatever it's looking at.
    private func limited(_ zoom: Float) -> Float {
        clamp(zoom, distance / (distance(of: .all) * 1.1), distance / (distance(of: .home) / 7))
    }

    // MARK: Every frame

    private var distance: Float { distance(of: shown) }

    private func distance(of view: View) -> Float {
        let t = tan(Self.field * .pi / 360)
        return max(view.wide / 2 / (t * aspect * (1 - hiddenSide)), view.tall / 2 / (t * (1 - hidden)))
    }

    func update(_ dt: Float, time: Float, isStill: Bool) {
        let e = isStill ? 1 : 1 - exp(-dt * 2.6), q = isStill ? 1 : 1 - exp(-dt * 3)
        shown.target += (view.target - shown.target) * e
        shown.yaw += (view.yaw - shown.yaw) * e
        shown.pitch += (view.pitch - shown.pitch) * e
        shown.wide += (view.wide - shown.wide) * e
        shown.tall += (view.tall - shown.tall) * e
        turn += (turnTo - turn) * e
        hidden += (covered - hidden) * e
        hiddenSide += (coveredSide - hiddenSide) * e
        if let (at, far) = following?() {
            zoomTo = limited(distance / (6.4 * (aspect < 0.8 ? 1.25 : 1) * far))
            slideTo = [at.x - shown.target.x + (far > 1.2 ? 0.5 : 0), at.y + 0.25 - shown.target.y + (far - 1) * 1.15, at.z - shown.target.z]
            tiltTo = (far > 1.2 ? 0.15 : 0.42) - shown.pitch
        }
        tilt += (tiltTo - tilt) * min(1, dt * 3)
        zoom += (zoomTo - zoom) * q
        slide += (slideTo - slide) * q
        if isStill { sway = 0 } else if !isTaken { sway += (0.07 * sin(time * 0.13) / zoom - sway) * e }
        if isStill { gliding = .zero } else if gliding != .zero {
            pan(from: .zero, to: gliding * dt)
            gliding *= exp(-dt * 5)
            if simd_length(gliding) < 0.02 { gliding = .zero }
        }
        aim()
    }

    private func aim() {
        let d = distance / zoom, pitch = shown.pitch + tilt, yaw = shown.yaw + turn + sway
        let target = shown.target + slide
        entity.look(at: target, from: target + Vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * d, relativeTo: nil)
        // A flake or a drop right by the lens would fill the screen.
        let near = max(0.5, min(1.4, d * 0.35))
        if var lens = entity.components[PerspectiveCameraComponent.self], abs(lens.near - near) > 0.01 {
            lens.near = near
            entity.components.set(lens)
        }
        let half = d * tan(Self.field * .pi / 360)
        entity.position += entity.orientation.act([hiddenSide * half * aspect, -hidden * half, 0])
    }

    // MARK: Points

    /// The spot on the grass under a point on screen.
    func ground(under point: SIMD2<Float>) -> Vec3? {
        let (from, along) = ray(point)
        guard along.y < -0.001 else { return nil }
        return from + along * ((IslandLand.grass - from.y) / along.y)
    }

    func ray(_ point: SIMD2<Float>) -> (from: Vec3, along: Vec3) {
        let t = tan(Self.field * .pi / 360)
        return (entity.position, simd_normalize(entity.orientation.act([point.x * t * aspect, point.y * t, -1])))
    }

    /// Where a spot on the island is on screen, -1 to 1 across and up.
    func screen(_ point: Vec3) -> SIMD2<Float>? {
        let local = entity.orientation.inverse.act(point - entity.position), t = tan(Self.field * .pi / 360)
        guard local.z < -0.1 else { return nil }
        return [local.x / (-local.z * t * aspect), local.y / (-local.z * t)]
    }
}

nonisolated extension IslandCamera.View {
    static let home = Self(yaw: -0.1, pitch: 0.32, target: [0.2, 1.5, 0.1], wide: 8.9, tall: 6.4)
    static let far = Self(yaw: -0.25, pitch: 0.33, target: [0.6, 1.2, 1.4], wide: 10.6, tall: 8)
    static let wide = Self(yaw: 0.04, pitch: 0.36, target: [0.9, 0.1, -0.6], wide: 18, tall: 9.6)
    static let all = Self(yaw: -0.2, pitch: 0.46, target: [-1.4, 0.6, -0.8], wide: 15, tall: 11)
    static let card = Self(yaw: -0.1, pitch: 0.3, target: [0.4, 1.1, 0.4], wide: 9.4, tall: 5)
    /// Only for filming the sign-in video (design/sign-in-animations/app-video).
    static let welcome = Self(yaw: -0.1, pitch: 0.3, target: [0.1, 1.25, 0.4], wide: 9.4, tall: 6.4)
    static let person = Self(yaw: 0.1, pitch: 0.1, target: [0.75, 1.3, 2.05], wide: 1.3, tall: 2.1)

    /// Up close to one goal's tree.
    static func plot(_ index: Int, top: Float) -> Self {
        let at = IslandGarden.plot(index)
        return Self(yaw: -0.18, pitch: 0.28, target: [at.x, 0.5 + top * 0.45, at.y], wide: max(4, top * 1.8), tall: max(4, top * 1.9))
    }

    /// Up close to something that can be built.
    static func item(_ item: IslandItem, hasLand: Bool) -> Self {
        switch item {
        case .fence: return Self(yaw: -0.3, pitch: 0.38, target: [-2.4, 0.4, 2.6], wide: 5, tall: 5)
        case .lights: return Self(yaw: -0.05, pitch: 0.36, target: [1.1, 0.3, 1.6], wide: 6.4, tall: 6)
        case .bridge: return Self(yaw: -0.12, pitch: 0.36, target: [6.6, 0.55, -0.5], wide: 5.4, tall: 5)
        case .land: return Self(yaw: 0.1, pitch: 0.42, target: [-6, 0.4, 1.4], wide: 10.4, tall: 7)
        case .fire: return Self(yaw: -0.05, pitch: 0.36, target: [-1.4, 0.5, 2.3], wide: 3.6, tall: 4)
        case .lighthouse: return Self(yaw: -0.12, pitch: 0.22, target: [8.7, 1.8, -5.6], wide: 5.4, tall: 6.6)
        case .windmill: return Self(yaw: -0.12, pitch: 0.24, target: [-3.35, 1.9, -2.75], wide: 4.6, tall: 5)
        case .balloon: return Self(yaw: -0.12, pitch: 0.14, target: [-9.4, 3.1, -3.2], wide: 5, tall: 5.6)
        default:
            let spot = item.spot(hasLand: hasLand), reach = max(3, item.info.room * 4.2)
            return Self(yaw: -0.12, pitch: 0.32, target: [spot.x, spot.y + 0.4, spot.z], wide: reach, tall: reach * 1.15)
        }
    }
}
