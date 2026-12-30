import RealityKit
import simd

/// One kitten: where it is, how it gets there, and how its body moves.
/// What it feels like doing is up to `IslandCats`.
@MainActor
final class IslandCat {
    enum Pose: Equatable { case stand, sit, wash, loaf, sleep, flop, stretch, wiggle }

    enum Move {
        case walk(SIMD2<Float>)
        /// Straight there, up or down, for the roof.
        case climb(Vec3)
        case hop(Vec3)
    }

    /// Go somewhere, then hold a pose for a while.
    struct Step {
        var moves: [Move] = []
        var speed: Float = 0.6
        var pose = Pose.sit
        var seconds: Float = 1
        var face: Float?
        /// Holds its tail straight up, the way a happy cat does.
        var isHappy = false
        var onArrive: (() -> Void)?
        var onDone: (() -> Void)?
    }

    let kitten: IslandKitten
    private(set) var at: Vec3
    private(set) var facing: Float
    private(set) var pose = Pose.sit
    /// Seconds in the current pose.
    private(set) var spent: Float = 0
    /// Something that carries it along, like someone's belly.
    var seat: (() -> Vec3)?
    /// Something to keep looking at.
    var watching: (() -> Vec3)?

    var isMoving: Bool { !moves.isEmpty }
    var isIdle: Bool { step == nil && steps.isEmpty }
    var ground: SIMD2<Float> { [at.x, at.z] }
    /// Not up on a roof or a belly.
    var isDown: Bool { seat == nil && !isHopping && at.y < IslandLife.height(at.x, at.z) + 0.1 }

    private var steps: [Step] = [], step: Step?, moves: [Move] = []
    private var isHopping = false, hopFrom = Vec3.zero, hopFor: Float = 0
    private var hasArrived = false

    private let root = Entity(), frame = Entity(), head = Entity(), open = Entity(), closed = Entity()
    private var legs: [Entity] = [], tail: [Entity] = []
    private var joints = Joints(), stride: Float = 0, moving: Float = 0, slope: Float = 0, blink: Float
    private let phase: Float

    private struct Joints {
        var up = IslandKitten.hips, pitch: Float = 0, roll: Float = 0, sway: Float = 0
        var nod: Float = 0, turn: Float = 0, tilt: Float = 0, low: Float = 0
        var front: SIMD2<Float> = .zero, back: SIMD2<Float> = .zero
        /// How long the legs look: 1 is full length, and less is tucked in.
        var reach: SIMD2<Float> = .one
        var lift: Float = 0.5, curl: Float = 0.15, wrap: Float = 0
    }

    init(_ kitten: IslandKitten, at spot: SIMD2<Float>, facing: Float, in world: IslandWorld) {
        self.kitten = kitten
        self.facing = facing
        at = [spot.x, IslandLife.height(spot.x, spot.y), spot.y]
        phase = kitten == .black ? 0 : 1.7
        blink = 2 + phase
        root.scale = Vec3(repeating: kitten.size)
        world.root.addChild(root)
        root.addChild(frame)
        let parts = kitten.parts
        func add(_ mesh: IslandMesh, to joint: Entity) { if let model = world.soft(mesh) { joint.addChild(model) } }
        add(parts.torso, to: frame)
        add(parts.head, to: head)
        add(parts.open, to: open)
        add(parts.closed, to: closed)
        head.addChild(open)
        head.addChild(closed)
        frame.addChild(head)
        for (i, mesh) in parts.legs.enumerated() {
            let leg = Entity()
            leg.position = IslandKitten.legsAt[i]
            add(mesh, to: leg)
            frame.addChild(leg)
            legs.append(leg)
        }
        for (i, mesh) in parts.tail.enumerated() {
            let part = Entity()
            part.position = i == 0 ? IslandKitten.tailAt : [0, 0, -IslandKitten.tailStep]
            add(mesh, to: part)
            (tail.last ?? frame).addChild(part)
            tail.append(part)
        }
    }

    var middle: Vec3 { at + [0, 0.17, 0] }

    // MARK: Telling it what to do

    func perform(_ list: [Step]) {
        guard !isHopping else {
            // It lands first.
            let landing = moves.first
            begin(list)
            if let landing { moves.insert(landing, at: 0) }
            isHopping = true
            return
        }
        begin(list)
    }

    private func begin(_ list: [Step]) {
        steps = list
        seat = nil
        watching = nil
        next()
    }

    private func next() {
        guard !steps.isEmpty else {
            step = nil
            return
        }
        let new = steps.removeFirst()
        step = new
        moves = new.moves
        hasArrived = false
        if !new.moves.isEmpty || pose != new.pose { spent = 0 }
        if new.moves.isEmpty { pose = new.pose }
    }

    /// Puts it somewhere at once, for when nothing should move.
    func place(at spot: SIMD2<Float>, facing: Float, _ pose: Pose) {
        (steps, step, moves, isHopping, seat, watching) = ([], nil, [], false, nil, nil)
        at = [spot.x, IslandLife.height(spot.x, spot.y), spot.y]
        (self.facing, self.pose, moving, slope) = (facing, pose, 0, 0)
        joints = shape(0)
        draw(isShut: pose == .sleep)
    }

    // MARK: Every frame

    func update(_ dt: Float, away: [SIMD2<Float>]) {
        let quick = 1 - exp(-dt * 10)
        var goal: Float = 0, rise: Float = 0
        spent += dt
        if let move = moves.first {
            let speed = step?.speed ?? 0.6
            switch move {
            case .walk(let to):
                goal = 1
                let gap = to - ground, far = simd_length(gap), reach = speed * dt
                if far <= reach + 0.015 {
                    at = [to.x, IslandLife.height(to.x, to.y), to.y]
                    moves.removeFirst()
                } else {
                    var spot = ground + gap / far * reach
                    // Steps around whoever is in the way.
                    for other in away {
                        let off = spot - other, near = simd_length(off)
                        guard near < 0.3, near > 0.001, simd_distance(to, other) > 0.3 else { continue }
                        let side = SIMD2(-gap.y, gap.x) / far
                        spot += (simd_dot(off, side) >= 0 ? side : -side) * (0.3 - near) * min(1, dt * 7)
                    }
                    face(atan2(gap.x, gap.y), quick)
                    let y = IslandLife.height(spot.x, spot.y)
                    rise = (y - at.y) / max(0.0001, reach)
                    at = [spot.x, y, spot.y]
                }
            case .climb(let to):
                goal = 1
                let gap = to - at, far = simd_length(gap), reach = speed * dt, flat = hypot2(gap.x, gap.z)
                if far <= reach + 0.01 {
                    at = to
                    moves.removeFirst()
                } else {
                    at += gap / far * reach
                    if flat > 0.01 { face(atan2(gap.x, gap.z), quick) }
                    rise = gap.y / max(0.05, flat)
                }
            case .hop(let to):
                if !isHopping { (isHopping, hopFrom, hopFor) = (true, at, 0) }
                let gap = to - hopFrom, flat = hypot2(gap.x, gap.z), seconds = 0.3 + 0.24 * simd_length(gap)
                // It crouches before it goes.
                hopFor += dt
                let q = clamp((hopFor - 0.22) / seconds), arc = 0.12 + 0.16 * flat + max(0, gap.y) * 0.22
                at = mix(hopFrom, to, q) + [0, 4 * q * (1 - q) * arc, 0]
                if flat > 0.01 { face(atan2(gap.x, gap.z), quick) }
                if q > 0 { rise = (gap.y + 4 * (1 - 2 * q) * arc) / max(0.25, flat) }
                if q >= 1 {
                    isHopping = false
                    moves.removeFirst()
                }
            }
            if moves.isEmpty {
                pose = step?.pose ?? .sit
                spent = 0
            }
        } else if let now = step {
            if !hasArrived {
                hasArrived = true
                spent = 0
                now.onArrive?()
            }
            if let seat { at = seat() }
            if let to = now.face { face(to, quick * 0.6) }
            if spent > now.seconds {
                next()
                now.onDone?()
            }
        } else if let seat {
            at = seat()
        }
        moving += (goal - moving) * quick
        slope += (atan(clamp(rise, -1.6, 1.6)) - slope) * quick
        let isRunning = (step?.speed ?? 0) > 1.1
        stride += dt * (isRunning ? 17 : 11) * (0.4 + 0.6 * moving)
        let to = shape(isRunning ? 1 : 0), e = 1 - exp(-dt * 11)
        joints = Self.eased(joints, to, e)
        blink -= dt
        if blink < -0.13 { blink = .random(in: 2...5.5) }
        draw(isShut: blink < 0 || isAsleep)
    }

    private var isAsleep: Bool { !isMoving && (pose == .sleep || pose == .flop) && spent > 0.8 || pose == .loaf && !isMoving && spent > 5 }

    private func face(_ to: Float, _ k: Float) { facing += atan2(sin(to - facing), cos(to - facing)) * k }

    private static func eased(_ a: Joints, _ b: Joints, _ k: Float) -> Joints {
        var r = a
        for key in [\Joints.up, \.pitch, \.roll, \.sway, \.nod, \.turn, \.tilt, \.low, \.lift, \.curl, \.wrap] as [WritableKeyPath<Joints, Float>] { r[keyPath: key] += (b[keyPath: key] - a[keyPath: key]) * k }
        for key in [\Joints.front, \.back, \.reach] as [WritableKeyPath<Joints, SIMD2<Float>>] { r[keyPath: key] += (b[keyPath: key] - a[keyPath: key]) * k }
        return r
    }

    private func shape(_ run: Float) -> Joints {
        var j = Joints()
        let t = spent + phase, breath = sin(t * 2.4) * 0.002
        if isHopping, hopFor < 0.22 {
            (j.up, j.pitch, j.lift) = (0.085, -0.15, 0.1)
            return j
        }
        if isHopping {
            // Stretched out, front paws first.
            (j.pitch, j.front, j.back, j.reach, j.lift, j.nod) = (-slope * 0.7, [-1.1, -1.1], [0.95, 0.95], [1, 1], 0.25, 0)
            return j
        }
        if isMoving {
            let s = sin(stride), c = cos(stride)
            if run > 0 {
                (j.front, j.back) = ([s * 0.95, sin(stride - 0.35) * 0.95], [-s * 0.95, -sin(stride - 0.35) * 0.95])
                (j.pitch, j.up, j.lift) = (c * 0.12, IslandKitten.hips + abs(c) * 0.028, 0.35)
            } else {
                (j.front, j.back) = ([s * 0.5, -s * 0.5], [-s * 0.5, s * 0.5])
                (j.sway, j.lift, j.up) = (s * 0.05, 0.55, IslandKitten.hips + abs(s) * 0.004)
            }
            if step?.isHappy == true { (j.lift, j.curl) = (1.3, 0.1) }
            j.pitch -= slope * 0.9
            j.nod = slope * 0.6
            return j
        }
        switch pose {
        case .stand:
            (j.turn, j.lift) = (sin(t * 0.8) * 0.4, step?.isHappy == true ? 1.3 : 0.6)
        case .sit, .wash:
            (j.up, j.pitch, j.nod) = (0.074 + breath, -0.6, 0.5)
            (j.front, j.back) = ([0.6, 0.6], [-0.85, -0.85])
            (j.lift, j.curl, j.wrap, j.reach) = (0.5, 0, 0.42, [1, 0.6])
            j.turn = sin(t * 0.7) * 0.45 + sin(t * 0.31) * 0.2
            if pose == .wash {
                // Licks a paw, then rubs it over an ear.
                let q = sin(t * 5.5), over = smooth(0.2, 0.7, sin(t * 0.9))
                j.front = [0.6, -1.65 - 0.5 * over + q * 0.16]
                (j.nod, j.turn, j.tilt) = (0.72 + q * 0.09, -0.32, -0.2 * over)
            }
            if let watching {
                let to = watching() - at, side = atan2(to.x, to.z) - facing
                j.turn = clamp(atan2(sin(side), cos(side)), -1.1, 1.1)
                j.nod = 0.5 - clamp(atan2(to.y - 0.3, max(0.1, hypot2(to.x, to.z))), -0.4, 0.75)
            }
        case .loaf:
            (j.up, j.front, j.back, j.reach) = (0.068 + breath, [-1.35, -1.35], [-1.2, -1.2], [0.55, 0.5])
            (j.lift, j.wrap, j.low, j.turn) = (-0.1, 0.5, -0.02, sin(t * 0.4) * 0.3)
        case .sleep:
            (j.up, j.front, j.back, j.reach) = (0.066 + breath * 2, [-1.4, -1.4], [-1.2, -1.2], [0.6, 0.5])
            (j.lift, j.wrap, j.low, j.nod, j.turn, j.tilt) = (-0.1, 0.62, -0.085, 0.2, 0.45, 0.22)
        case .flop:
            // On one side, with a slow roll and a stretch now and then.
            let q = smooth(0.55, 0.95, sin(t * 0.75))
            (j.up, j.roll) = (0.082, 1.42 + 0.75 * q)
            (j.front, j.back) = ([-0.75 - 0.5 * q, -0.45 - 0.7 * q], [0.45 + 0.25 * q, 0.7])
            (j.nod, j.turn, j.lift, j.curl, j.wrap) = (-0.18 * q, 0, 0.1, 0.05, 0.14 * sin(t * 1.3))
        case .stretch:
            let q = sin(min(1, t * 0.6) * .pi / 2)
            (j.pitch, j.up, j.nod) = (0.42 * q, 0.142, -0.6 * q)
            (j.front, j.back, j.lift) = ([-1.25 * q, -1.25 * q], [-0.42 * q, -0.42 * q], 0.9)
        case .wiggle:
            // Low at the front, busy at the back.
            (j.up, j.pitch, j.nod, j.sway) = (0.098, 0.13, -0.18, sin(t * 17) * 0.13)
            (j.front, j.back, j.lift, j.wrap) = ([-0.7, -0.7], [-0.3, -0.3], 0.25, sin(t * 9) * 0.25)
        }
        return j
    }

    private func draw(isShut: Bool) {
        let j = joints, pitch = euler(j.pitch, 0, 0)
        root.position = at
        root.orientation = euler(0, facing, 0)
        frame.position = [0, j.up, IslandKitten.legsAt[2].z - 0.095]
        frame.orientation = euler(0, j.sway, 0) * euler(0, 0, j.roll) * pitch
        head.position = IslandKitten.headAt + [0, j.low, 0]
        head.orientation = euler(j.nod, 0, 0) * euler(0, j.turn, 0) * euler(0, 0, j.tilt)
        let angles = [j.front.x, j.front.y, j.back.x, j.back.y]
        for (i, leg) in legs.enumerated() {
            let reach = i < 2 ? j.reach.x : j.reach.y
            // Feet that are down stay on the ground, however the body leans.
            let joint = j.up + pitch.act(IslandKitten.legsAt[i]).y, angle = angles[i] + j.pitch
            let isPlanted = abs(j.roll) < 0.2 && abs(angle) < 0.75 && !isHopping && reach > 0.9
            let long = isPlanted ? clamp(joint / (IslandKitten.leg * max(0.6, moving > 0.5 ? 1 : cos(angle))), 0.5, 1.45) : reach
            leg.orientation = euler(angles[i], 0, 0)
            leg.scale = [1, long, 1]
        }
        let swish = sin(stride * 0.25 + spent * 1.5 + phase) * 0.12
        // The curl is for the whole tail, shared out between its joints.
        let share = 4 / Float(tail.count - 1)
        for (i, part) in tail.enumerated() {
            part.orientation = i == 0 ? euler(j.lift - (abs(j.roll) < 0.2 ? j.pitch * -0.1 : 0), j.wrap * 0.6 + swish, 0) : euler(j.curl * share, (j.wrap + swish * 1.3) * share, 0)
        }
        open.isEnabled = !isShut
        closed.isEnabled = isShut
    }
}
