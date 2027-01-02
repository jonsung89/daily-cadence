import RealityKit
import simd
import UIKit

/// The little person: where they are, what they're doing, and how their arms
/// and legs move while they do it.
@MainActor
final class IslandLife {
    enum Act {
        case idle, look, pet, smell, water, build, cheer, wave, sit, read, lift, stretch
        case weights, jacks, pushups, drink, breathe, lightsOut, home, write, photo, tea
        case swing, peek, fish, show, toss, wipe, paint, bubbles, ukulele, pat, crouch, jump, leap, swim, shake, flakes, cocoa, kite, roast, eat, reach, raise, gaze, lie, tan, angel, benchRead, lieRead
    }

    enum Carry: Equatable { case usual, nothing, tool(IslandTool.Kind) }

    /// Walk somewhere, then do something there for a while.
    struct Step {
        var path: [SIMD2<Float>] = []
        var act = Act.idle
        var seconds: Float = 0.05
        var face: Float?
        var carry = Carry.usual
        /// How fast to get there. Walking is 0.72.
        var speed: Float = 0.72
        var onArrive: (() -> Void)?
        var onDone: (() -> Void)?
    }

    unowned let world: IslandWorld
    private(set) var at = SIMD2<Float>(0.75, 2.05)
    private(set) var facing: Float = 0.1
    private(set) var act = Act.idle
    /// Seconds spent on what they're doing now, once they're there.
    private(set) var spent: Float = 0
    var isWalking: Bool { !path.isEmpty }
    /// Off while someone is choosing how they look.
    var isFree = true
    private(set) var fun: IslandFun!

    private var path: [SIMD2<Float>] = []
    private var steps: [Step] = []
    private var step: Step?
    private var hasArrived = false
    /// Watering or building, which nothing should interrupt.
    private(set) var isBusy = false

    private let root = Entity(), body = Entity(), torso = Entity()
    let head = Entity()
    private let arms = [Entity(), Entity()], legs = [Entity(), Entity()]
    private let lamp = PointLight()
    private var clothes: [IslandPerson.Outfit: [Entity]] = [:]
    private var wearing: IslandPerson.Outfit?
    private var drawnLook: IslandLook?
    private var tools: [IslandTool.Kind: IslandTool] = [:]
    private var holding: IslandTool.Kind?

    // How far each joint has moved. They ease toward the pose.
    private var braced = false
    private var pose = Pose(), moving: Float = 0, sitting: Float = 0, lying: Float = 0, stride: Float = 0

    struct Pose {
        var left: Float = 0, right: Float = 0
        var leftOut: Float = 0.1, rightOut: Float = 0.1
        var bow: Float = 0, dip: Float = 0, nod: Float = 0, turn: Float = 0
        var up: Float = 0, split: Float = 0, roll: Float = 0, spin: Float = 0
        var leftLeg: Float = 0, rightLeg: Float = 0
    }

    init(world: IslandWorld) {
        self.world = world
        world.root.addChild(root)
        root.scale = Vec3(repeating: 1.08)
        root.addChild(body)
        for part in [torso, head] + arms + legs { body.addChild(part) }
        head.position.y = IslandPerson.neck
        lamp.light.color = UIColor(red: 1, green: 0.7, blue: 0.35, alpha: 1)
        lamp.light.intensity = 0
        lamp.light.attenuationRadius = 2.8
        lamp.position = [0.16, 0.4, 0.3]
        root.addChild(lamp)
        fun = IslandFun(life: self, world: world)
        place(on: "front")
    }

    // MARK: Clothes

    /// Puts on what suits their look and the weather.
    func dress() async {
        let look = world.scene.look
        if look != drawnLook {
            weak let island = world
            let made = await meshes(look, outfit)
            guard island != nil else { return }
            clothes.values.joined().forEach { $0.removeFromParent() }
            clothes = [:]
            drawnLook = look
            wearing = nil
            for part in tools.values { part.root.removeFromParent() }
            tools = [:]
            holding = nil
            let wide = IslandPerson.shoulderApart(look)
            for (i, s) in ([-1, 1] as [Float]).enumerated() {
                arms[i].position = [s * wide, IslandPerson.shoulder, 0]
                legs[i].position = [s * IslandPerson.hipApart, IslandPerson.hip, 0]
            }
            keep(made, as: outfit)
        }
        wear(outfit)
    }

    private var outfit: IslandPerson.Outfit {
        if act == .tan { return .sun }
        if isInWater { return .swim }
        switch world.scene.sky.weather {
        case .rain: return .rain
        case .snow: return .snow
        default: return .usual
        }
    }

    private func meshes(_ look: IslandLook, _ outfit: IslandPerson.Outfit) async -> IslandPerson.Parts {
        await Task.detached(priority: .userInitiated) { IslandPerson.parts(look, outfit) }.value
    }

    private func keep(_ parts: IslandPerson.Parts, as outfit: IslandPerson.Outfit) {
        var models: [Entity] = []
        for (mesh, joint) in [(parts.torso, torso), (parts.head, head)] + zip(parts.arms, arms) + zip(parts.legs, legs) {
            guard let model = world.soft(mesh) else { continue }
            model.isEnabled = false
            joint.addChild(model)
            models.append(model)
        }
        clothes[outfit]?.forEach { $0.removeFromParent() }
        clothes[outfit] = models
    }

    private func wear(_ next: IslandPerson.Outfit) {
        guard next != wearing else { return }
        if clothes[next] == nil {
            guard let look = drawnLook else { return }
            clothes[next] = []
            Task { [weak self, weak world] in
                // The island can be gone by the time the clothes are made.
                guard let made = await self?.meshes(look, next), let self, world != nil, look == drawnLook else { return }
                keep(made, as: next)
                wearing = nil
            }
            return
        }
        guard clothes[next]?.isEmpty == false else { return }
        clothes.forEach { outfit, models in models.forEach { $0.isEnabled = outfit == next } }
        wearing = next
    }

    // MARK: Getting around

    private static let places: [String: SIMD2<Float>] = [
        "sand": [-0.55, 4.7], "yard": [0.2, 2.4], "camp": [-1.0, 2.08], "door": [-1.45, 0.45], "path": [-0.85, 1.25], "mid": [-0.05, 1.65], "front": [0.75, 2.05], "shore": [1.5, 3.55],
        "west": [-2.05, 1.65], "tree": [2.62, 1.0], "east": [3.2, 0.42], "bank": [3.75, -0.42], "bridge": [4.6, -0.6], "bend": [7.7, -0.6], "isle": [8.35, 0.1], "pour": [0.98, 1.28],
        "edge": [-3.95, 1.42], "land": [-6.3, 2.3], "back": [2.15, -2.0], "rear": [1.7, -3.9], "side": [-4.5, 0.2], "left": [-4.4, -1.3],
    ]
    private static let paths: [(String, String)] = [
        ("shore", "sand"), ("front", "yard"), ("mid", "yard"), ("path", "camp"), ("mid", "camp"), ("door", "path"), ("path", "mid"), ("path", "west"), ("mid", "front"), ("front", "shore"),
        ("front", "tree"), ("tree", "east"), ("east", "bank"), ("bank", "bridge"), ("bridge", "bend"), ("bend", "isle"), ("front", "pour"), ("mid", "pour"), ("west", "edge"), ("edge", "land"),
        ("east", "back"), ("back", "rear"), ("edge", "side"), ("side", "left"),
    ]
    /// Where to stand to water each goal's tree: the nearest place, then a spot.
    private static let beds: [(String, SIMD2<Float>?)] = [
        ("pour", nil), ("west", [-2.8, 1.3]), ("east", [3.3, -0.85]), ("back", [1.35, -2.6]), ("west", [-2.15, 2.15]), ("back", [3.55, -2.7]),
        ("left", nil), ("rear", [1.1, -4.1]), ("left", [-5.1, -2.9]), ("rear", [2.4, -3.9]), ("left", [-4.6, -3.8]), ("rear", [4.5, -4.1]),
    ]

    static func nearest(_ spot: SIMD2<Float>) -> String { places.min { distance($0.value, spot) < distance($1.value, spot) }?.key ?? "front" }

    private func way(to place: String) -> [SIMD2<Float>] {
        if at.x > 4.5, at.y > 0.1, at.x < 7.4 {
            let bank = Self.named("bank")
            return [[at.x, 1.1], [4.72, 1.1], [4.4, 0.15], bank] + Self.way(from: bank, to: place)
        }
        return Self.way(from: at, to: place)
    }

    /// The way to a place along the paths, so nobody walks through the house.
    static func way(from spot: SIMD2<Float>, to place: String) -> [SIMD2<Float>] {
        let start = nearest(spot)
        var from: [String: String] = [start: start], queue = [start]
        while let next = queue.first, next != place {
            queue.removeFirst()
            for (a, b) in paths {
                let other = a == next ? b : b == next ? a : nil
                if let other, from[other] == nil {
                    from[other] = next
                    queue.append(other)
                }
            }
        }
        guard from[place] != nil else { return [] }
        var route = [place]
        while let last = route.last, last != start, let before = from[last] { route.append(before) }
        let points = route.reversed().compactMap { places[$0] }
        return points.count > 1 ? Array(points.dropFirst()) : points
    }

    static func height(_ x: Float, _ z: Float) -> Float {
        let t = (x - 6.25) / 2.75 + 0.5
        if t > 0, t < 1, abs(z + 0.6) < 0.5 { return IslandLand.grass - 0.02 + 0.42 * cos((t - 0.5) * 1.76) - 0.125 }
        return z > 2.6 ? IslandLand.height(x, z) : IslandLand.grass + IslandLand.rise(x, z)
    }

    private var isInWater: Bool { at.y > 5 && Self.height(at.x, at.y) < -0.12 }
    var place: Vec3 { root.position }
    /// Lying down, their middle is behind where they stand.
    var middle: Vec3 { root.position - Vec3(sin(facing), 0, cos(facing)) * 0.48 * lying }

    /// On their back, for a while yet.
    var isLying: Bool { !isWalking && hasArrived && Self.lyingActs.contains(act) && (step?.seconds ?? 0) >= 8 }
    /// Standing with nothing in particular to do.
    var isStandingAround: Bool { !isWalking && isFree && !isBusy && [.idle, .look, .smell].contains(act) }
    /// Where they're walking to.
    var goal: SIMD2<Float>? { path.last }
    /// Where a cat would lie on them.
    var belly: Vec3 { body.convert(position: [0, 0.3, 0.1], to: world.root) }
    private static let lyingActs: [Act] = [.lie, .tan, .lieRead]

    /// A spot in front of them.
    func ahead(_ far: Float, _ side: Float = 0) -> SIMD2<Float> {
        [at.x + sin(facing) * far + cos(facing) * side, at.y + cos(facing) * far - sin(facing) * side]
    }

    /// Where the end of something they hold is.
    func tip(_ kind: IslandTool.Kind? = nil) -> Vec3 {
        guard let kind else { return arms[1].convert(position: [0, -0.18, 0.02], to: world.root) }
        return tool(kind).tip.position(relativeTo: world.root)
    }

    /// Puts them somewhere at once, standing still.
    func place(on place: String, facing: Float = 0.1) {
        fun.stop()
        (at, self.facing) = (Self.places[place] ?? at, facing)
        (path, steps, step) = ([], [], nil)
        routine = nil
        (act, spent, isBusy) = (.idle, 0, false)
        stopWaiting()
        (moving, sitting, lying) = (0, 0, 0)
    }

    static func named(_ place: String) -> SIMD2<Float> { places[place] ?? .zero }

    /// Starts a list of things to do. A step's `place` is walked to along paths.
    func perform(_ list: [(place: String?, step: Step)]) {
        steps = []
        var from = at
        for (place, step) in list {
            var step = step
            if let place {
                let now = at
                at = from
                step.path = way(to: place) + step.path
                at = now
            }
            if let last = step.path.last { from = last }
            steps.append(step)
        }
        begin()
    }

    private func begin() {
        guard !steps.isEmpty else {
            step = nil
            routine = nil
            (act, spent) = (.idle, 0)
            return
        }
        let next = steps.removeFirst()
        step = next
        (path, act, spent, hasArrived) = (next.path, next.act, 0, false)
    }

    /// Does something from the list of activities.
    func start(_ activity: IslandActivity) {
        guard !isBusy else { return }
        routine = nil
        fun.start(activity)
    }

    // MARK: When a task is finished

    /// Walks over and waters a goal's tree. Returns when the water lands.
    func water(_ plot: Int) async {
        guard !world.isStill, isFree else { return }
        fun.stop()
        routine = nil
        isBusy = true
        let tree = IslandGarden.plot(plot)
        let bed = plot < Self.beds.count ? Self.beds[plot] : ("rear", tree + [0, 0.5])
        var route = way(to: bed.0)
        if let spot = bed.1 { route.append(spot) }
        let stand = route.last ?? at
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var step = Step(path: route, act: .water, seconds: 2.7, face: atan2(tree.x - stand.x, tree.y - stand.y), speed: hurry(route))
            wait(for: done)
            step.onArrive = { [weak self] in self?.fun.pour(onto: tree) { self?.stopWaiting() } }
            steps = [step, Step(act: .cheer, seconds: 1.1, onDone: { [weak self] in self?.isBusy = false })]
            begin()
        }
    }

    /// Walks to what's being built and hammers. Returns when the piece goes in.
    func hammer(_ item: IslandItem, done part: Float) async {
        guard !world.isStill, isFree else { return }
        routine = nil
        isBusy = true
        let (stand, look) = site(item, part)
        let home = Self.places.min { distance($0.value, stand) < distance($1.value, stand) }?.key ?? "front"
        let route = way(to: home) + [stand]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var step = Step(path: route, act: .build, seconds: 1.5, face: look, speed: hurry(route))
            wait(for: done)
            step.onDone = { [weak self] in self?.stopWaiting() }
            steps = [step, Step(act: .cheer, seconds: 1.2, onDone: { [weak self] in self?.isBusy = false })]
            begin()
        }
    }

    /// Whoever asked for the job. Told once: when it's done, or when
    /// something else comes up.
    private var waiting: CheckedContinuation<Void, Never>?

    private func wait(for done: CheckedContinuation<Void, Never>) {
        stopWaiting()
        waiting = done
    }

    /// Lets go of whoever is waiting, for when there's something else to see.
    func stopWaiting() {
        waiting?.resume()
        waiting = nil
    }

    /// Fast enough that nobody waits long.
    private func hurry(_ route: [SIMD2<Float>]) -> Float {
        var far: Float = 0, last = at
        for point in route {
            far += distance(last, point)
            last = point
        }
        return max(1.3, far / 1.8)
    }

    private func site(_ item: IslandItem, _ part: Float) -> (SIMD2<Float>, Float) {
        func toward(_ from: SIMD2<Float>, _ to: SIMD2<Float>) -> Float { atan2(to.x - from.x, to.y - from.y) }
        switch item {
        case .bridge: return ([max(4.6, 4.7 + 2.75 * (part - 0.12)), -0.6], .pi / 2)
        case .land: return ([-4.05, 1.42], -1.5)
        case .fence:
            let posts: [SIMD2<Float>] = [[-3.75, 1.75], [-3.15, 2.65], [-2.3, 3.4], [-1.25, 3.85], [-0.7, 3.95]], post = posts[min(4, Int(part * 5))]
            let stand = SIMD2<Float>(post.x * 0.86 + 0.05, post.y * 0.88)
            return (stand, toward(stand, post))
        case .lights: return ([1.75, 2.6], 0.6)
        default:
            let hasLand = world.scene.shows(.land), spot = item.spot(hasLand: hasLand), to = SIMD2<Float>(spot.x, spot.z), info = item.info
            if let stand = info.stand, !(hasLand && info.landSpot != nil) { return (stand, toward(stand, to)) }
            let from = to.x < -4.6 ? SIMD2<Float>(-6.3, 2.3) : [0.6, 1.6], along = from - to
            let stand = to + along / max(0.01, length(along)) * (info.room + 0.28)
            return (stand, toward(stand, to))
        }
    }

    /// Ends anything they were doing for fun and has them face the camera.
    func standForPicture() {
        fun.stop()
        isFree = false
        place(on: "front", facing: 0.1)
    }

    func hop() {
        guard !isWalking, !isBusy, !world.isStill else { return }
        fun.stop()
        perform([(nil, Step(act: .cheer, seconds: 0.9))])
    }

    // MARK: On their own

    private var last: Int = 0

    private var choices: [IslandRoutine] = []
    private var routine: IslandRoutine?
    private var pending: IslandRoutine?
    private var previous: IslandRoutine?
    #if DEBUG
    var repeating: IslandRoutine?
    #endif

    func consider(_ routines: [IslandRoutine]) {
        let sky = world.scene.sky
        if let routine, !isBusy, !routines.contains(routine) || !routine.suits(sky) {
            fun.stop()
            steps = []
            path = []
            begin()
        }
        guard routines != choices else { return }
        pending = routines.first { !choices.contains($0) && $0.suits(sky) }
        choices = routines
    }

    private func startRoutine(_ next: IslandRoutine) {
        routine = next
        previous = next
        play(next)
    }

    private func wander() {
        let scene = world.scene
        #if DEBUG
        if let repeating { return play(repeating) }
        #endif
        if !choices.isEmpty {
            let suitable = choices.filter { $0.suits(scene.sky) }
            if suitable.contains(.sleep) { return startRoutine(.sleep) }
            let first = pending
            pending = nil
            if let first, suitable.contains(first) {
                return startRoutine(first)
            }
            if Bool.random(), let next = suitable.filter({ $0 != previous }).randomElement() ?? suitable.randomElement() {
                return startRoutine(next)
            }
        }
        if fun.startSomething() { return }
        var ideas = ["look", "pet", "smell", "sea", "look"]
        if scene.sky.weather == .rain {
            ideas = ["look", "door", "look"]
        } else {
            if scene.has(.bench) { ideas += ["bench", "bench"] }
            if scene.has(.bridge) { ideas.append("isle") }
            if scene.has(.land) { ideas.append("land") }
            for hobby in scene.hobbies { ideas += ["\(hobby)", "\(hobby)"] }
        }
        last = (last + Int.random(in: 1..<max(2, ideas.count))) % ideas.count
        let anywhere = ["west", "path", "front", "tree", "mid"].randomElement() ?? "front"
        switch ideas[last] {
        case "pet":
            guard let cat = world.cats?.callForPetting() else { return perform([(anywhere, Step(act: .look, seconds: 2.4))]) }
            perform([(cat.near, Step(path: [cat.stand], act: .pet, seconds: 3.4, face: cat.face, onDone: cat.done))])
        case "sea": perform([("shore", Step(act: .look, seconds: 4, face: 0.15))])
        case "door": perform([("door", Step(act: .look, seconds: 3))])
        case "smell": perform([(anywhere, Step(act: .smell, seconds: 2.6))])
        case "bench": perform([("tree", Step(path: [[2.62, 1.98]], act: .sit, seconds: 7, face: -0.45))])
        case "land": perform([("land", Step(act: .look, seconds: 4, face: 0.2))])
        case "isle": perform([("isle", Step(act: .look, seconds: 4, face: 0.4))])
        case "run":
            let lap = ["path", "mid", "front", "shore", "front", "tree", "east", "tree", "front"].map(Self.named)
            perform([("west", Step(path: lap, act: .cheer, seconds: 1.4, carry: .nothing, speed: 1.75))])
        case "read": perform([("front", Step(act: .read, seconds: 7, face: 0.15, carry: .tool(.book)))])
        case "lift": perform([("front", Step(act: .lift, seconds: 5, face: 0.1, carry: .tool(.bell)))])
        case "stretch": perform([("shore", Step(act: .stretch, seconds: 6, face: 0.1, carry: .nothing))])
        default: perform([(anywhere, Step(act: .look, seconds: 2.4))])
        }
    }

    // MARK: Every frame

    func update(_ dt: Float) {
        wear(outfit)
        guard !world.isStill else {
            stand()
            return
        }
        let quick = 1 - exp(-dt * 9)
        var walking: Float = 0, isRunning = false
        if let next = path.first {
            let speed = step?.speed ?? 0.72, gap = next - at, far = length(gap), reach = speed * dt
            if far <= reach + 0.02 {
                at = next
                path.removeFirst()
            } else {
                at += gap / far * reach
                facing = Self.turn(facing, atan2(gap.x, gap.y), quick)
                walking = 1
            }
            isRunning = speed > 1.2
        } else {
            if step != nil, !hasArrived {
                hasArrived = true
                spent = 0
                step?.onArrive?()
            }
            spent += dt
            if let face = step?.face { facing = Self.turn(facing, face, quick * 0.7) }
            if let now = step, spent > now.seconds {
                begin()
                now.onDone?()
            } else if step == nil, isFree, spent > 1.6 {
                wander()
            }
        }
        fun.update(dt)
        move(dt, walking: walking, isRunning: isRunning, quick)
    }

    /// The short way around from one direction to another.
    private static func turn(_ from: Float, _ to: Float, _ k: Float) -> Float { from + atan2(sin(to - from), cos(to - from)) * k }

    private var groundHeight: Float {
        let props = world.keepsakes
        let mat = props.mat.map { abs(at.x - $0.at.x) < 0.74 && abs(at.y - $0.at.y) < 0.34 } ?? false
        return Self.height(at.x, at.y) + props.stepHeight(at: at) + (mat ? 0.043 : 0)
    }

    private func stand() {
        root.isEnabled = true
        root.position = [at.x, groundHeight, at.y]
        root.orientation = euler(0, facing, 0)
        hold(carried(isWalking: false))
        apply(Pose(), at: 0)
    }

    private func carried(isWalking: Bool) -> IslandTool.Kind? {
        if act == .lightsOut, !isWalking, spent > 1.2 { return nil }
        switch step?.carry ?? .usual {
        case .nothing: return nil
        case .tool(let kind): return kind
        case .usual: break
        }
        if act == .water { return .can }
        if act == .build { return .hammer }
        if act == .cheer, !isWalking { return nil }
        guard isFree else { return nil }
        return world.scene.sky.weather == .rain ? .umbrella : world.scene.sky.isDark ? .lamp : nil
    }

    private func tool(_ kind: IslandTool.Kind) -> IslandTool {
        if let made = tools[kind] { return made }
        let made = IslandTool(kind, world.scene.look, in: world)
        if made.isTwoHanded {
            body.addChild(made.root)
        } else {
            made.root.position = [0, -0.18, 0.03]
            arms[1].addChild(made.root)
        }
        tools[kind] = made
        return made
    }

    private func hold(_ kind: IslandTool.Kind?) {
        guard kind != holding else { return }
        if let holding { tools[holding]?.root.isEnabled = false }
        if let kind { tool(kind).root.isEnabled = true }
        holding = kind
    }

    /// How close a cup is to being sipped from, 0 to 1.
    private static func sip(_ u: Float) -> Float {
        let q = u.truncatingRemainder(dividingBy: 3.2)
        return smooth(1.1, 1.7, q) * (1 - smooth(2.5, 3.1, q))
    }

    private func move(_ dt: Float, walking: Float, isRunning: Bool, _ quick: Float) {
        let doing = walking > 0 ? nil : act, u = spent
        moving += (walking - moving) * quick
        let seated = [Act.sit, .benchRead, .ukulele, .roast, .eat, .write, .breathe].contains(doing)
        let seat: Float = seated ? 1 : doing == .read ? 0.75 : doing == .pat ? 0.25 : 0
        sitting += (seat - sitting) * quick
        lying += (([.lie, .tan, .angel, .lieRead].contains(doing) ? 1 : 0) - lying) * quick * 0.7
        stride += dt * (isRunning ? 13 : 8)
        let swing = sin(stride) * (isRunning ? 0.95 : 0.55) * moving
        var to = Pose()
        (to.left, to.right, to.bow) = (-swing * 0.8, swing * 0.8, isRunning && walking > 0 ? 0.16 : 0)
        if let doing { Self.shape(doing, u, &to) }

        let held = carried(isWalking: walking > 0)
        hold(held)
        if walking > 0 {
            switch held {
            case .mower: (to.left, to.right, to.leftOut, to.rightOut, to.bow) = (-1.05, -1.05, -0.05, -0.05, 0.16)
            case .net, .jar: (to.right, to.rightOut) = (-1.5, 0.15)
            case .rod: to.right = -0.7
            case .cocoa: (to.left, to.right, to.leftOut, to.rightOut) = (-1.42, -1.42, -0.42, -0.42)
            default: break
            }
            if isInWater { (to.left, to.right, to.leftOut, to.rightOut) = (-1 + sin(stride) * 0.5, -1 - sin(stride) * 0.5, 1, 1) }
        }
        if held == .can, doing != .water { to.right = -0.5 }
        if held == .umbrella { (to.right, to.rightOut) = (-0.95, 0) }
        if held == .lamp, doing != .pet, doing != .lightsOut { to.right = -0.75 }
        facing += to.spin * dt
        (to.leftLeg, to.rightLeg) = (swing - 1.45 * sitting, -swing - 1.45 * sitting)
        let light: Float = held == .lamp ? 2600 : 0
        lamp.light.intensity += (light - lamp.light.intensity) * quick

        // Up on a seat, or down on the ground.
        let isOnBench = act == .sit || act == .benchRead || act == .write
        let visible = act != .home || isWalking
        if root.isEnabled != visible { root.isEnabled = visible }
        let y = groundHeight + to.up + abs(sin(stride)) * (isRunning ? 0.05 : 0.022) * moving + (isOnBench ? 0.13 : -0.15) * sitting + 0.13 * lying
        root.position = [at.x, y, at.y]
        root.orientation = euler(0, facing, 0)
        to.dip += sin(world.time * 2.2) * 0.004

        let e = 1 - exp(-dt * 14)
        func ease(_ joint: WritableKeyPath<Pose, Float>, _ value: Float) { pose[keyPath: joint] += (value - pose[keyPath: joint]) * e }
        ease(\.left, to.left)
        ease(\.right, to.right)
        ease(\.leftOut, to.leftOut)
        ease(\.rightOut, to.rightOut)
        ease(\.bow, to.bow - 1.5 * lying)
        ease(\.roll, to.roll)
        ease(\.split, to.split)
        ease(\.nod, to.nod - to.bow * 0.4)
        ease(\.turn, to.turn)
        ease(\.dip, to.dip)
        ease(\.leftLeg, to.leftLeg)
        ease(\.rightLeg, to.rightLeg)
        apply(pose, at: u)
    }

    private func apply(_ pose: Pose, at u: Float) {
        if braced {
            braced = false
            arms[0].scale = .one
            arms[1].scale = .one
        }
        arms[0].orientation = euler(pose.left, 0, -pose.leftOut)
        arms[1].orientation = euler(pose.right, 0, pose.rightOut)
        legs[0].orientation = euler(pose.leftLeg, 0, -pose.split)
        legs[1].orientation = euler(pose.rightLeg, 0, pose.split)
        body.orientation = euler(pose.bow, 0, pose.roll)
        body.position.y = pose.dip
        head.orientation = euler(pose.nod, pose.turn, 0)
        if act == .pushups, !isWalking, !world.isStill { pushup(u) }
        guard let holding, let held = tools[holding] else { return }
        switch holding {
        case .can: held.root.orientation = euler(act == .water && !isWalking ? 0.95 + 0.4 * min(1, u * 3) : 0.5, 0, 0)
        case .lamp: held.root.orientation = euler(-pose.right, 0, 0)
        case .jar: held.root.orientation = (body.orientation * arms[1].orientation).inverse
        case .weights, .glass, .journal, .camera:
            // Reach forward as the camera rises, keeping its back clear of the face.
            if holding == .camera {
                braced = true
                let reach = 1 + 0.38 * smooth(1.02, 2.32, -pose.left)
                for arm in arms { arm.scale.y = reach }
            }
            let left = arms[0].position + arms[0].orientation.act([0, -0.165 * arms[0].scale.y, 0])
            let right = arms[1].position + arms[1].orientation.act([0, -0.165 * arms[1].scale.y, 0])
            held.position(holding, left: left, right: right, time: u, needsSeat: world.keepsakes.bench == nil && !world.scene.has(.bench))
        case .cocoa, .tea:
            let sip = (act == .cocoa || act == .tea) && !isWalking ? Self.sip(u) : 0
            held.root.position = [0, 0.455 + 0.138 * sip, 0.2 + 0.022 * sip]
            held.root.orientation = euler(-0.5 * sip, 0, 0)
        case .stick:
            let isEating = act == .eat
            held.handle?.isEnabled = !isEating
            held.treat?.position = isEating ? [0, -0.075, 0.045] : [0, 0, 0.47]
        case .book:
            // Held up over their face when they're on their back.
            let over = euler(-2.1, 0, 0), isUp = act == .lieRead && !isWalking
            held.root.orientation = isUp ? over : euler(0, 0, 0)
            held.root.position = isUp ? Vec3(0, 0.62, 0.42) - over.act([0, 0.33, 0.235]) : .zero
        default: break
        }
    }

    /// Roll onto the toes, then plant the palms at fixed points on the mat.
    /// Match the short arms to the changing height of the shoulders.
    private func pushup(_ u: Float) {
        braced = true
        let down = smooth(0.35, 1.12, u) * (1 - smooth(5.35, 6.24, u))
        let pitch = down * (1.31 - 0.075 * cos((u - 1.12) * 4.45))
        body.orientation = euler(pitch, 0, 0)
        body.position.y = 0.1 * sin(pitch)
        head.orientation = euler(-0.23 * down, 0, 0)
        for arm in arms {
            let shoulder = body.position + body.orientation.act(arm.position)
            let palm = Vec3(shoulder.x, 0.04, 0.46)
            let reach = body.orientation.inverse.act(palm - shoulder)
            let planted = smooth(1.04, 1.21, pitch)
            arm.orientation = simd_slerp(arm.orientation, simd_quatf(from: [0, -1, 0], to: normalize(reach)), planted)
            arm.scale.y = mix(1, length(reach) / 0.165, planted)
        }
    }

    /// The marshmallow browns as it toasts, 0 to 1.
    func toast(_ amount: Float) {
        guard let treat = tools[.stick]?.treat, var material = treat.model?.materials.first as? PhysicallyBasedMaterial else { return }
        let color = IslandColor("#ffffff").mixed(with: IslandColor("#a8662f"), amount * 0.85).ui
        material.baseColor.tint = color
        treat.model?.materials = [material]
    }

    // MARK: One shape for each thing they do

    private static func shape(_ act: Act, _ u: Float, _ p: inout Pose) {
        func arms(_ left: Float, _ right: Float, out: Float? = nil) {
            (p.left, p.right) = (left, right)
            if let out { (p.leftOut, p.rightOut) = (out, out) }
        }
        switch act {
        case .idle, .look: p.turn = sin(u * 1.1) * 0.4
        case .pet: (p.bow, p.dip, p.right, p.nod) = (0.55, -0.05, -1.05 + sin(u * 6) * 0.16, 0.12)
        case .smell: (p.bow, p.dip, p.nod) = (0.5, -0.04, 0.15 + 0.06 * sin(u * 3))
        case .water:
            arms(-0.7, -1.15)
            (p.bow, p.nod) = (0.1, 0.1)
        case .build: (p.right, p.bow, p.nod) = (-1.3 + abs(sin(u * 7)) * 0.95, 0.28, 0.12)
        case .cheer:
            arms(p.left, -0.2)
            (p.rightOut, p.leftOut, p.up) = (2.6 + sin(u * 9) * 0.25, 2.6 - sin(u * 9) * 0.25, abs(sin(u * 7)) * 0.09)
        case .wave: (p.right, p.rightOut) = (0, 2.6 + sin(u * 9) * 0.25)
        case .sit:
            arms(-0.5, -0.5)
            (p.turn, p.nod) = (sin(u * 0.5) * 0.4, 0.04)
        case .read, .benchRead:
            arms(-1.05, -1.05, out: -0.22)
            (p.nod, p.turn) = (0.32, sin(u * 0.9) * 0.1)
        case .weights:
            let q = 0.5 - 0.5 * cos(u * 3.5)
            arms(-0.38, -0.38, out: 0.48 + 1.92 * q)
            p.nod = -0.07 * q
        case .jacks:
            let phase = u * 2 * Float.pi / 0.96
            let q = 0.5 - 0.5 * cos(phase)
            arms(0, 0, out: 0.22 + 2.25 * q)
            p.split = 0.42 * q
            p.up = 0.083 * abs(sin(phase)) - 0.017 * q
        case .pushups: arms(-1.25, -1.25, out: 0)
        case .drink:
            let pour = smooth(0.38, 1, u) * (1 - smooth(2.1, 2.7, u))
            let drink = smooth(2.9, 3.65, u) * (1 - smooth(4.5, 5.2, u))
            arms(-1.05 - 0.98 * pour, -1.06 - 1.03 * drink)
            p.leftOut = -0.16 * pour
            p.rightOut = -0.48 - 0.16 * drink
            p.nod = 0.22 * pour - 0.18 * drink
        case .breathe:
            let breath = sin(u * 1.4)
            arms(-0.67, -0.67, out: 0.12)
            p.nod = 0.08 + 0.055 * breath
            p.dip = 0.012 * breath
        case .lightsOut:
            p.nod = 0.26 * smooth(0.3, 1.2, u)
            p.right = -1.2 + 0.95 * smooth(0.45, 1.3, u)
        case .home: break
        case .write:
            arms(-1.04, -1.14 + 0.045 * sin(u * 12))
            p.leftOut = -0.3
            p.rightOut = -0.58 + 0.13 * sin(u * 3)
            p.nod = 0.32
        case .photo:
            let up = smooth(0.3, 1.15, u) * (1 - smooth(3.2, 4.18, u))
            arms(-1.02 - 1.30 * up, -1.02 - 1.30 * up, out: -0.24 + 0.12 * up)
            p.nod = 0.24 - 0.26 * up
        case .lift: (p.right, p.rightOut) = (-0.35, 0.5 + (sin(u * 3) * 0.5 + 0.5) * 2.2)
        case .stretch:
            let q = sin(u * 1.05) * 0.5 + 0.5
            (p.leftOut, p.rightOut, p.dip) = (0.3 + 2.45 * q, 0.3 + 2.45 * q, -0.02 * (1 - q))
        case .swing: (p.left, p.right, p.bow, p.up) = (0, u < 0.3 ? -2.5 : -2.5 + 2 * min(1, (u - 0.3) * 6), u < 0.3 ? -0.1 : 0.35, u < 0.42 ? 0.1 * sin(u / 0.42 * .pi) : 0)
        case .peek:
            arms(-0.5, -1.35)
            (p.nod, p.turn) = (-0.12 + sin(u * 2) * 0.06, -0.15)
        case .fish:
            if u > 5.6 {
                arms(-1.6, -1.75 + sin(u * 26) * 0.08)
                (p.leftOut, p.bow) = (-0.2, -0.2)
            } else {
                arms(-0.85, u < 0.9 ? -2.4 + min(1, u * 1.6) * 1.35 : -1.05)
                (p.leftOut, p.nod) = (-0.25, 0.08)
            }
        case .show:
            arms(-0.2, -2.2)
            (p.leftOut, p.rightOut, p.up, p.nod) = (0.5, 0.95, abs(sin(u * 5)) * 0.04, -0.12)
        case .toss:
            let q = u.truncatingRemainder(dividingBy: 3.8)
            if q < 1 { (p.right, p.rightOut, p.turn, p.bow) = (0.7 * q, 1.1, 0.3, 0.15) }
            else if q < 1.4 { (p.right, p.rightOut, p.bow) = (-1.4, 0.5, 0.3) }
            else { (p.right, p.nod, p.turn) = (-0.2, -0.05, 0.1) }
        case .wipe: p.right = -2.4 + sin(u * 7) * 0.12
        case .paint:
            arms(-0.6, -1.35 + sin(u * 2.3) * 0.22)
            (p.rightOut, p.turn, p.nod) = (sin(u * 1.7) * 0.3, sin(u * 0.7) * 0.15, 0.02)
        case .bubbles: (p.right, p.rightOut, p.nod) = (-2.05, -0.3, -0.12 - 0.05 * sin(u * 3))
        case .ukulele:
            arms(-0.95, -0.72 + sin(u * 10) * 0.13)
            (p.leftOut, p.rightOut) = (-0.1, -0.42)
            (p.nod, p.turn, p.roll) = (0.08 + 0.07 * sin(u * 3.2), 0.16 * sin(u * 1.6), 0.05 * sin(u * 3.2))
        case .pat:
            arms(-1.25 + sin(u * 7) * 0.25, -1.25 - sin(u * 7) * 0.25, out: -0.05)
            (p.bow, p.nod) = (0.62, 0.1)
        case .crouch:
            arms(-1.2, -1.35 + 0.2 * min(1, u))
            (p.bow, p.dip) = (0.75, -0.07)
        case .jump:
            let q = abs(sin(u * 4.2))
            (p.up, p.leftOut, p.rightOut) = (q * 0.19, 0.5 + 0.7 * q, 0.5 + 0.7 * q)
        case .leap: (p.up, p.leftOut, p.rightOut) = (0.5 * sin(min(1, u / 0.55) * .pi), 2.5, 2.5)
        case .swim:
            arms(-0.7 + sin(u * 3) * 0.3, -0.7 - sin(u * 3) * 0.3, out: 1.25)
            p.turn = sin(u) * 0.3
        case .shake: (p.roll, p.leftOut, p.rightOut, p.turn) = (sin(u * 30) * 0.09, 0.7, 0.7, sin(u * 30) * 0.3)
        case .flakes: (p.nod, p.leftOut, p.rightOut, p.spin) = (-0.55, 1.15 + 0.1 * sin(u * 2), 1.15 - 0.1 * sin(u * 2), 0.6)
        case .cocoa, .tea:
            let q = sip(u)
            arms(-1.42 - 0.5 * q, -1.42 - 0.5 * q, out: -0.42)
            p.nod = 0.08 - 0.16 * q
        case .kite:
            arms(-1.9 + sin(u * 1.9) * 0.1, -2.15 + sin(u * 1.9) * 0.14)
            (p.leftOut, p.rightOut, p.nod, p.bow, p.turn) = (-0.15, 0.1, -0.32, -0.1 - 0.04 * sin(u * 1.9), 0.25)
        case .roast:
            arms(-0.4, -1 + 0.05 * sin(u * 1.5))
            p.nod = 0.05
        case .eat: (p.right, p.rightOut, p.nod) = (-2.1 + 0.12 * sin(u * 8), -0.4, 0.05 * sin(u * 8))
        case .reach:
            arms(-0.6, -1.9 + sin(u * 2) * 0.2)
            (p.rightOut, p.turn, p.up) = (sin(u * 1.4) * 0.4, sin(u * 1.4) * 0.3, 0.02 * abs(sin(u * 4)))
        case .raise:
            let q = -1.3 - min(1.3, u * 0.8)
            arms(q, q, out: -0.1)
            p.nod = -0.1 - min(0.3, u * 0.15)
        case .gaze: (p.nod, p.turn) = (-0.4, sin(u * 0.6) * 0.12)
        case .lie: (p.leftOut, p.rightOut, p.turn) = (2.55, 2.55, sin(u * 0.4) * 0.15)
        case .lieRead:
            arms(-1.95, -1.95, out: -0.2)
            (p.nod, p.turn) = (0.12, sin(u * 0.9) * 0.08)
        case .tan: (p.leftOut, p.rightOut) = (2.55, 0.25)
        case .angel:
            let q = 0.5 + 0.5 * sin(u * 3.4)
            (p.leftOut, p.rightOut, p.split) = (0.5 + 1.3 * q, 0.5 + 1.3 * q, 0.1 + 0.35 * q)
        }
    }
}
