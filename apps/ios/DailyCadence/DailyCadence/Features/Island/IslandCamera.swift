import RealityKit
import simd

/// Where the island is seen from. It eases between set views, and someone can
/// turn it with a drag and move closer with a pinch.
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
    var following: (() -> (Vec3, Float))?
    private var tilt: Float = 0
    private var isHeld = false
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
        (zoomTo, slideTo) = (1, .zero)
        turnTo = 0
        if !animated {
            shown = view
            (zoom, slide, turn, tilt) = (1, .zero, 0, 0)
            (hidden, hiddenSide) = (covered, coveredSide)
            aim(0, isStill: true)
        }
    }

    private var turnTo: Float = 0

    // MARK: Hands

    private var turnFrom: Float = 0, zoomFrom: Float = 1

    func dragBegan() { turnFrom = turn }
    func dragged(by width: Float) {
        turn = clamp(turnFrom - width * 0.006, -1.3, 1.3)
        turnTo = turn
    }

    func pinchBegan() {
        (zoomFrom, isHeld) = (zoom, true)
        following = nil
    }

    /// Moves closer around the spot under the fingers, given as -1 to 1 across
    /// and up the screen.
    func pinched(by scale: Float, around point: SIMD2<Float>) {
        let before = ground(under: point)
        zoom = clamp(zoomFrom * scale, 0.7, 7)
        zoomTo = zoom
        aim(0, isStill: true)
        if let before, let after = ground(under: point) {
            slide.x = clamp(slide.x + clamp(before.x - after.x, -3, 3), -11, 11)
            slide.z = clamp(slide.z + clamp(before.z - after.z, -3, 3), -9, 8)
        }
        slideTo = slide
        aim(0, isStill: true)
    }

    func pinchEnded() { isHeld = false }

    func zoom(by factor: Float) {
        following = nil
        zoomTo = clamp(zoomTo * factor, 0.7, 7)
        if zoomTo <= 1 { slideTo = .zero }
    }

    // MARK: Every frame

    private var distance: Float {
        let t = tan(Self.field * .pi / 360)
        return max(shown.wide / 2 / (t * aspect * (1 - hiddenSide)), shown.tall / 2 / (t * (1 - hidden)))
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
        var tiltTo: Float = 0
        if let (at, far) = following?() {
            zoomTo = clamp(distance / (6.4 * (aspect < 0.8 ? 1.25 : 1) * far), 1, 7)
            slideTo = [at.x - shown.target.x + (far > 1.2 ? 0.5 : 0), 0.85 - shown.target.y + (far - 1) * 1.15, at.z - shown.target.z]
            tiltTo = (far > 1.2 ? 0.15 : 0.42) - shown.pitch
        }
        tilt += (tiltTo - tilt) * min(1, dt * 3)
        if !isHeld {
            zoom += (zoomTo - zoom) * q
            slide += (slideTo - slide) * q
        }
        aim(time, isStill: isStill || isHeld)
    }

    private func aim(_ time: Float, isStill: Bool) {
        let d = distance / zoom, pitch = shown.pitch + tilt, yaw = shown.yaw + turn + (isStill ? 0 : 0.07 * sin(time * 0.13) / zoom)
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
