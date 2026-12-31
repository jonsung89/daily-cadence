import RealityKit
import simd
import UIKit

/// What the little person gets up to between tasks. It depends on the
/// weather, the season and the time of day.
nonisolated enum IslandActivity: String, CaseIterable {
    case butterflies, fishing, rocks, benchReading, mowing, painting, bubbles, ukulele, clouds, sandcastle, swimming, sunbathing
    case puddles, paperBoat, snowman, snowAngel, snowflakes, cocoa, kite, leaves, stars, marshmallows, fireflies, lantern, grassReading

    var title: String {
        switch self {
        case .butterflies: "Catching butterflies"
        case .fishing: "Fishing"
        case .rocks: "Skipping rocks"
        case .benchReading: "Reading on the bench"
        case .grassReading: "Reading in the grass"
        case .mowing: "Mowing the lawn"
        case .painting: "Painting a picture"
        case .bubbles: "Blowing bubbles"
        case .ukulele: "Playing the ukulele"
        case .clouds: "Watching the clouds"
        case .sandcastle: "Building a sandcastle"
        case .swimming: "Going for a swim"
        case .sunbathing: "Lying in the sun"
        case .puddles: "Jumping in puddles"
        case .paperBoat: "Sailing a paper boat"
        case .snowman: "Building a snowman"
        case .snowAngel: "Making a snow angel"
        case .snowflakes: "Catching snowflakes"
        case .cocoa: "Sipping hot cocoa"
        case .kite: "Flying a kite"
        case .leaves: "Jumping in the leaves"
        case .stars: "Looking at the stars"
        case .marshmallows: "Toasting marshmallows"
        case .fireflies: "Chasing fireflies"
        case .lantern: "Sending up a lantern"
        }
    }

    /// Whether today is a day for it.
    func suits(_ sky: IslandSky, hasBench: Bool) -> Bool {
        let isWet = sky.weather == .rain || sky.weather == .snow, isSunny = sky.weather == .sunny && !sky.isDark, isWarm = isSunny && sky.season != .winter
        let isDry = !sky.isDark && !isWet, isClearNight = sky.isDark && !isWet
        switch self {
        case .butterflies, .mowing, .sandcastle, .swimming, .sunbathing: return isWarm
        case .fishing: return !sky.isDark && sky.weather != .snow && sky.weather != .wind
        case .rocks: return isDry
        case .benchReading: return isDry && hasBench
        case .grassReading: return isDry && sky.season != .winter
        case .painting, .bubbles, .clouds: return isSunny
        case .ukulele: return !isWet
        case .puddles, .paperBoat: return sky.weather == .rain
        case .snowman, .snowAngel, .snowflakes: return sky.weather == .snow
        case .cocoa: return sky.weather == .snow || (sky.season == .winter && sky.weather != .rain)
        case .kite: return sky.weather == .wind && !sky.isDark
        case .leaves: return sky.season == .autumn && isDry
        case .stars, .marshmallows, .lantern: return isClearNight
        case .fireflies: return isClearNight && sky.season != .winter
        }
    }

    /// How much farther back to look from, to fit it all in.
    var far: Float {
        switch self {
        case .kite: 1.75
        case .lantern: 1.5
        case .stars: 1.35
        default: 1
        }
    }
}

/// Runs the activities and the small things in them. Anything made here is
/// only for fun: it melts, washes away or floats off.
@MainActor
final class IslandFun {
    private unowned let life: IslandLife
    private unowned let world: IslandWorld
    private(set) var now: IslandActivity?
    private var recent: [IslandActivity] = []
    private let root = Entity()
    private var time: Float { world.time }

    // What's going on in the current activity.
    private var beat: Float = 0, count = -1, isFree = false, freeFor: Float = 0, hasSplashed = false

    init(life: IslandLife, world: IslandWorld) {
        (self.life, self.world) = (life, world)
        world.root.addChild(root)
    }

    // MARK: Starting and stopping

    func startSomething() -> Bool {
        let sky = world.scene.sky, isWet = sky.weather == .rain || sky.weather == .snow
        if !isWet, Float.random(in: 0..<1) < 0.22 { return false }
        let today = IslandActivity.allCases.filter { $0.suits(sky, hasBench: world.scene.has(.bench)) }
        guard let next = today.filter({ !recent.contains($0) }).randomElement() ?? today.randomElement() else { return false }
        start(next)
        return true
    }

    func start(_ activity: IslandActivity) {
        stop()
        (beat, count, isFree, freeFor, hasSplashed) = (0, -1, false, 0, false)
        now = activity
        recent = Array(([activity] + recent).prefix(6))
        var steps = plan(activity)
        if var last = steps.popLast() {
            last.step.onDone = { [weak self] in self?.stop() }
            steps.append(last)
        }
        life.perform(steps)
    }

    /// Puts away what was being used. Things left behind fade by themselves.
    func stop() {
        guard now != nil else { return }
        now = nil
        for prop in ["butterfly", "bobber", "stone", "towel", "kite", "camp", "streak", "line", "steam", "fireflies"] { things[prop]?.isEnabled = false }
        life.toast(0)
    }

    private func plan(_ activity: IslandActivity) -> [(place: String?, step: IslandLife.Step)] {
        typealias Step = IslandLife.Step
        let flat = Float.pi / 2, at = IslandLife.named, y = IslandLand.grass
        switch activity {
        case .butterflies:
            return [
                ("west", Step(carry: .tool(.net))),
                (nil, Step(path: ["path", "mid", "front", "mid"].map(at) + [[0.2, 2.3]], act: .swing, seconds: 1.3, carry: .tool(.net), speed: 1.6)),
                (nil, Step(act: .peek, seconds: 2.4, carry: .tool(.net), onArrive: { [weak self] in self?.isFree = true })),
            ]
        case .fishing:
            return [
                ("sand", Step(path: [[-0.75, 5.12]], act: .fish, seconds: 7.6, face: 0.12, carry: .tool(.rod))),
                (nil, Step(act: .show, seconds: 2.2, face: 0.1, carry: .tool(.fish))),
                (nil, Step(act: .wave, seconds: 1.2, carry: .nothing, onArrive: { [weak self] in
                    guard let self else { return }
                    ring(life.ahead(1.2), 0.5)
                })),
            ]
        case .rocks: return [("sand", Step(path: [[-0.3, 5.12]], act: .toss, seconds: 7.6, face: 0.2, carry: .nothing)), (nil, Step(act: .cheer, seconds: 1.1, carry: .nothing))]
        case .benchReading: return [("tree", Step(path: [[2.62, 1.98]], act: .benchRead, seconds: 9, face: -0.45, carry: .tool(.book)))]
        case .grassReading: return [("yard", Step(act: .lieRead, seconds: 18, face: flat, carry: .tool(.book)))]
        case .mowing:
            return [
                ("west", Step(carry: .tool(.mower))),
                (nil, Step(path: ["path", "mid", "front", "tree", "front"].map(at) + [[0.35, 2.6], at("mid"), at("path")], act: .wipe, seconds: 1.8, carry: .tool(.mower), speed: 0.55)),
            ]
        case .painting:
            return [
                ("yard", Step(act: .paint, seconds: 8.4, face: 0.55, carry: .tool(.brush), onArrive: { [weak self] in
                    guard let self else { return }
                    leave(.easel, at: [life.at.x + 0.36, y, life.at.y + 0.5], turn: 0.55 + .pi + 0.5)
                })),
                (nil, Step(act: .cheer, seconds: 1.1, carry: .nothing)),
            ]
        case .bubbles: return [("front", Step(act: .bubbles, seconds: 7, face: 0.3, carry: .tool(.wand)))]
        case .ukulele: return [("yard", Step(act: .ukulele, seconds: 8.5, face: 0.2, carry: .tool(.ukulele)))]
        case .clouds: return [("yard", Step(act: .lie, seconds: 13, face: flat, carry: .nothing))]
        case .sandcastle:
            return [
                ("sand", Step(path: [[-1.05, 4.74]], act: .pat, seconds: 4.6, face: 0.75, carry: .nothing, onArrive: { [weak self] in self?.leave(.castle, at: [Self.castle.x, IslandLand.height(Self.castle.x, Self.castle.y), Self.castle.y]) })),
                (nil, Step(act: .cheer, seconds: 1.3, carry: .nothing)),
            ]
        case .swimming:
            return [
                ("sand", Step(path: [[-0.5, 5.4], [-0.8, 6.6]], act: .swim, seconds: 1.6, carry: .nothing)),
                (nil, Step(path: [[-0.2, 7.2], [0.7, 6.7]], act: .swim, seconds: 3.6, face: 0.2, carry: .nothing)),
                (nil, Step(path: [[-0.4, 5.5], [-0.55, 4.75]], act: .shake, seconds: 1.1, carry: .nothing)),
            ]
        case .sunbathing:
            return [("sand", Step(path: [[-0.32, 4.86]], act: .tan, seconds: 14, face: flat, carry: .nothing, onArrive: { [weak self] in self?.show("towel", at: [-0.86, IslandLand.height(-0.86, 4.86) + 0.012, 4.86]) }))]
        case .puddles:
            return [
                ("yard", Step(act: .jump, seconds: 5, face: 0.1, carry: .nothing, onArrive: { [weak self] in
                    guard let self else { return }
                    leave(.puddle, at: [life.at.x, y + 0.035, life.at.y])
                })),
                (nil, Step(act: .cheer, seconds: 1, carry: .nothing)),
            ]
        case .paperBoat:
            return [
                ("sand", Step(path: [[-0.45, 5.2]], act: .crouch, seconds: 1.8, face: 0.1, carry: .nothing, onArrive: { [weak self] in
                    guard let self else { return }
                    leave(.boat, at: [life.at.x + 0.05, 0.05, life.at.y + 0.5])
                })),
                (nil, Step(act: .wave, seconds: 3, face: 0.1)),
            ]
        case .snowman:
            return [
                ("yard", Step(path: [[0.05, 2.62]], act: .pat, seconds: 5.8, face: 1.2, carry: .nothing, onArrive: { [weak self] in self?.leave(.snowman, at: [0.56, y, 2.84], turn: -0.15) })),
                (nil, Step(act: .cheer, seconds: 1.5, face: 0.4, carry: .nothing)),
            ]
        case .snowAngel:
            return [
                ("yard", Step(act: .angel, seconds: 4.6, face: flat, carry: .nothing, onArrive: { [weak self] in
                    guard let self else { return }
                    leave(.angel, at: [life.at.x, y + 0.04, life.at.y])
                })),
                (nil, Step(path: [[0.75, 2.3]], act: .look, seconds: 2.6, face: -1.3, carry: .nothing)),
            ]
        case .snowflakes: return [("front", Step(act: .flakes, seconds: 5, carry: .nothing))]
        case .cocoa: return [("door", Step(act: .cocoa, seconds: 7, face: 0.3, carry: .tool(.cocoa)))]
        case .kite: return [("sand", Step(path: [[-0.6, 4.9]], act: .kite, seconds: 11, face: 0.5, carry: .nothing))]
        case .leaves:
            return [
                ("front", Step(act: .wave, seconds: 0.9, face: -0.9, carry: .nothing, onArrive: { [weak self] in self?.leave(.leaves, at: [0.1, y + 0.03, 2.45]) })),
                (nil, Step(path: [[0.42, 2.32]], act: .leap, seconds: 0.55, face: flat, carry: .nothing, speed: 1.75)),
                (nil, Step(act: .angel, seconds: 4, face: flat, carry: .nothing, onArrive: { [weak self] in self?.scatter() })),
                (nil, Step(act: .cheer, seconds: 1, carry: .nothing)),
            ]
        case .stars: return [("sand", Step(path: [[-0.32, 4.86]], act: .lie, seconds: 14, face: flat, carry: .nothing))]
        case .marshmallows: return [("camp", Step(act: .roast, seconds: 10, face: -1.05, carry: .tool(.stick))), (nil, Step(act: .eat, seconds: 2.4, face: -0.2, carry: .tool(.stick)))]
        case .fireflies:
            return [
                ("west", Step(carry: .tool(.jar))),
                (nil, Step(path: ["path", "mid", "front"].map(at), act: .reach, seconds: 3, carry: .tool(.jar), speed: 1.6)),
                (nil, Step(act: .peek, seconds: 3.4, carry: .tool(.jar), onArrive: { [weak self] in self?.isFree = true })),
            ]
        case .lantern:
            return [
                ("sand", Step(path: [[-0.4, 4.85]], act: .raise, seconds: 2.2, face: 0.15, carry: .nothing, onArrive: { [weak self] in
                    guard let self else { return }
                    let spot = life.ahead(0.3)
                    leave(.lantern, at: [spot.x, IslandLand.height(life.at.x, life.at.y) + 0.7, spot.y])
                })),
                (nil, Step(act: .gaze, seconds: 5, face: 0.15, carry: .nothing)),
            ]
        }
    }

    // MARK: Things

    private var things: [String: Entity] = [:]

    private static func soft(_ hex: String) -> IslandPaint { IslandPaint(hex, snow: 0) }

    private static func flat(_ hex: String, opacity: Float = 1) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: IslandColor(hex).ui)
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        material.faceCulling = .none
        return material
    }

    private static func shape(_ mesh: IslandMesh, _ material: any RealityKit.Material) -> ModelEntity {
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(mesh.positions)
        descriptor.normals = MeshBuffers.Normals(mesh.normals)
        descriptor.primitives = .triangles(mesh.indices)
        guard let resource = try? MeshResource.generate(from: [descriptor]) else { return ModelEntity() }
        let model = ModelEntity(mesh: resource, materials: [material])
        model.components.set(DynamicLightShadowComponent(castsShadow: false))
        return model
    }

    private func thing(_ name: String) -> Entity {
        if let made = things[name] { return made }
        let made = Self.make(name, in: world)
        made.isEnabled = false
        root.addChild(made)
        things[name] = made
        return made
    }

    private func show(_ name: String, at spot: Vec3) {
        let entity = thing(name)
        entity.position = spot
        entity.isEnabled = true
    }

    private static func make(_ name: String, in world: IslandWorld) -> Entity {
        let entity = Entity(), clear = soft("#ffffff")
        func add(_ mesh: IslandMesh) { if let model = world.soft(mesh) { entity.addChild(model) } }
        /// A part that moves by itself.
        func part(_ mesh: IslandMesh, at spot: Vec3 = .zero) {
            guard let model = world.soft(mesh) else { return }
            model.position = spot
            entity.addChild(model)
        }
        switch name {
        case "butterfly":
            for s in [-1, 1] as [Float] {
                let wing = Entity()
                let big = shape(.disc(0.075, clear, segments: 16), flat("#f2a65a")), small = shape(.disc(0.05, clear, segments: 14), flat("#8fb6e8"))
                big.position = [s * 0.065, 0, -0.02]
                small.position = [s * 0.045, 0.002, 0.055]
                wing.addChild(big)
                wing.addChild(small)
                entity.addChild(wing)
            }
            add(.sphere(0.018, soft("#4b3a2c"), scale: [1, 1, 3], segments: 8))
        case "bobber":
            var mesh = IslandMesh.sphere(0.045, soft("#d9553f"), segments: 12)
            mesh.add(.sphere(0.03, soft("#ffffff"), segments: 10), at: [0, 0.035, 0])
            add(mesh)
        case "stone": add(.sphere(0.05, soft("#8f8a84"), scale: [1, 0.4, 1], segments: 10))
        case "towel":
            var mesh = IslandMesh()
            for i in 0..<7 { mesh.add(.box(0.17, 0.014, 0.46, soft(i % 2 == 0 ? "#e58f70" : "#fff6e8"), round: 0.004), at: [Float(i - 3) * 0.17, 0, 0]) }
            add(mesh)
        case "camp":
            var mesh = IslandMesh()
            for i in 0..<8 { mesh.add(.sphere(0.07, soft("#a9a39b"), segments: 10), at: [cos(Float(i) * 0.785) * 0.24, 0.03, sin(Float(i) * 0.785) * 0.24]) }
            for i in 0..<3 { mesh.add(.cylinder(0.034, 0.038, 0.34, soft("#8f6240"), segments: 8), at: [0, 0.09, 0], turned: simd_quatf(angle: Float(i) * 2.1, axis: [0, 1, 0]) * euler(1.25, 0, 0)) }
            add(mesh)
            if let flame = world.glowing(.sphere(0.1, soft("#ff9d3f"), segments: 14)) {
                flame.position.y = 0.2
                flame.name = "flame"
                entity.addChild(flame)
            }
            let light = PointLight()
            light.light.color = UIColor(red: 1, green: 0.66, blue: 0.3, alpha: 1)
            light.light.intensity = 5000
            light.light.attenuationRadius = 3.5
            light.position.y = 0.45
            entity.addChild(light)
            entity.position = [-1.6, IslandLand.grass, 2.5]
        case "kite":
            var sail = IslandMesh(), cross = IslandMesh()
            sail.polygon([[0, 0.42, 0], [-0.27, 0.08, 0], [0, -0.4, 0], [0.27, 0.08, 0]], clear)
            cross.add(.box(0.045, 0.8, 0.004, clear, round: 0.001), at: [0, 0, 0.006])
            cross.add(.box(0.52, 0.045, 0.004, clear, round: 0.001), at: [0, 0.08, 0.006])
            entity.addChild(shape(sail, flat("#e07a45")))
            entity.addChild(shape(cross, flat("#fff6e8")))
            for hex in ["#f2c64b", "#8fb6d6", "#e58fa0", "#fff6e8"] { entity.addChild(shape(.sphere(0.05, clear, scale: [1.5, 0.6, 0.4], segments: 8), flat(hex))) }
        case "streak": entity.addChild(shape(.box(2.6, 0.05, 0.01, clear, round: 0.003), flat("#ffffff")))
        case "line": for _ in 0..<14 { entity.addChild(shape(.cylinder(0.0045, 0.0045, 1, clear, segments: 5), flat("#ffffff", opacity: 0.85))) }
        case "steam": for _ in 0..<3 { entity.addChild(shape(.sphere(0.03, clear, segments: 8), flat("#ffffff"))) }
        case "fireflies": for _ in 0..<7 { entity.addChild(shape(.sphere(0.022, clear, segments: 8), flat("#ffe07a"))) }
        case "snowman":
            let snow = soft("#f6fbff"), coal = soft("#3b332e")
            part(.sphere(0.27, snow, segments: 22), at: [0, 0.22, 0])
            var middle = IslandMesh.sphere(0.2, snow, segments: 20)
            for s in [-1, 1] as [Float] { middle.add(.cylinder(0.01, 0.015, 0.34, soft("#7a5240"), segments: 6), at: [s * 0.3, 0.08, 0], turned: euler(0, 0, s * -1.1)) }
            for y in [0.05, -0.05] as [Float] { middle.add(.sphere(0.018, coal, segments: 8), at: [0, y, 0.195]) }
            part(middle, at: [0, 0.57, 0])
            var head = IslandMesh.sphere(0.15, snow, segments: 20)
            for s in [-1, 1] as [Float] { head.add(.sphere(0.018, coal, segments: 8), at: [s * 0.05, 0.03, 0.138]) }
            head.add(.cone(0.024, 0.13, soft("#e8843c"), segments: 8), at: [0, -0.01, 0.19], turned: euler(.pi / 2, 0, 0))
            head.add(.cylinder(0.13, 0.13, 0.02, coal), at: [0, 0.12, 0])
            head.add(.cylinder(0.085, 0.09, 0.13, coal), at: [0, 0.19, 0])
            head.add(.torus(0.13, 0.035, soft("#d9553f"), segments: 22), at: [0, -0.12, 0], turned: euler(.pi / 2, 0, 0))
            part(head, at: [0, 0.84, 0])
        case "puddle": entity.addChild(shape(IslandMesh.disc(0.4, clear, segments: 26), flat("#cfe4f2", opacity: 0.75)))
        case "angel":
            for (x, z, a, b, turn) in [(-0.88, 0, 0.16, 0.16, 0), (-0.5, 0, 0.26, 0.13, 0), (-0.6, -0.22, 0.26, 0.17, 0.5), (-0.6, 0.22, 0.26, 0.17, -0.5), (-0.16, 0, 0.2, 0.24, 0)] as [(Float, Float, Float, Float, Float)] {
                let print = shape(.disc(1, clear, segments: 24), flat("#9db6d4", opacity: 0.8))
                print.position = [x, 0, z]
                print.scale = [a, 1, b]
                print.orientation = euler(0, turn, 0)
                entity.addChild(print)
            }
        case "castle":
            let sand = soft("#ecd5a4"), roof = soft("#dfc48e")
            var mesh = IslandMesh.cylinder(0.27, 0.32, 0.08, roof, segments: 18).moved([0, 0.03, 0])
            for (x, z, h) in [(-0.15, 0, 0.2), (0.15, 0.02, 0.24), (0, 0.14, 0.15), (0, -0.08, 0.34)] as [(Float, Float, Float)] {
                mesh.add(.cylinder(0.06, 0.075, h, sand), at: [x, 0.06 + h / 2, z])
                mesh.add(.cone(0.075, 0.08, roof, segments: 12), at: [x, 0.1 + h, z])
            }
            mesh.add(.sphere(0.03, soft("#f7c9bd"), segments: 8), at: [0.1, 0.1, 0.25])
            add(mesh)
        case "easel":
            let wood = soft("#b98559")
            var mesh = IslandMesh()
            for (x, z, turn) in [(-0.15, 0, 0.12), (0.15, 0, -0.12), (0, -0.16, 0)] as [(Float, Float, Float)] {
                mesh.add(.cylinder(0.014, 0.016, 0.8, wood, segments: 8), at: [x, 0.38, z], turned: euler(z == 0 ? 0 : 0.3, 0, -turn))
            }
            mesh.add(.box(0.46, 0.36, 0.02, soft("#fffaf0"), round: 0.004), at: [0, 0.6, 0.03])
            add(mesh)
            // Sky, field, sun, house and tree, one dab at a time.
            for (i, (hex, x, y)) in ([("#8cc9e8", 0, 0.68), ("#8fbf62", 0, 0.51), ("#f2c64b", 0.12, 0.7), ("#c4704c", -0.08, 0.56), ("#5f9148", 0.11, 0.56)] as [(String, Float, Float)]).enumerated() {
                let dab = shape(IslandMesh.disc(0.1, clear, segments: 20).moved(.zero, turned: euler(.pi / 2, 0, 0)), flat(hex))
                dab.position = [x, y, 0.045 + Float(i) * 0.002]
                entity.addChild(dab)
            }
        case "boat":
            for z in [-0.04, 0.04] as [Float] {
                var side = IslandMesh()
                side.polygon([[-0.2, 0.09, 0], [-0.11, 0, 0], [0.11, 0, 0], [0.2, 0.09, 0]], clear)
                let model = shape(side, flat("#ffffff"))
                model.position.z = z
                model.orientation = euler(z * 6, 0, 0)
                entity.addChild(model)
            }
            var sail = IslandMesh()
            sail.polygon([[-0.09, 0.09, 0], [0.09, 0.09, 0], [0, 0.24, 0]], clear)
            entity.addChild(shape(sail, flat("#e4eef5")))
        case "lantern":
            if let paper = world.glowing(.cylinder(0.13, 0.09, 0.24, soft("#ffd9a0"), segments: 16)) { entity.addChild(paper) }
            add(IslandMesh.cylinder(0.13, 0.13, 0.012, soft("#e8a05a"), segments: 16).moved([0, 0.12, 0]))
            let light = PointLight()
            light.light.color = UIColor(red: 1, green: 0.66, blue: 0.3, alpha: 1)
            light.light.intensity = 2200
            light.light.attenuationRadius = 3
            entity.addChild(light)
        case "leaves":
            for i in 0..<70 { entity.addChild(shape(.sphere(1, clear, segments: 6), flat(["#d98236", "#c8553d", "#e8b04a", "#a8643a"][i % 4]))) }
        case "tide":
            // A thin sheet of water with a foam edge, lying on the slope of the beach.
            entity.addChild(shape(Self.tide(from: 0.02, to: 0.93), flat("#bfe9e4", opacity: 0.6)))
            entity.addChild(shape(Self.tide(from: 0.9, to: 1), flat("#ffffff", opacity: 0.9)))
        default: break
        }
        return entity
    }

    /// Where the sandcastle goes, and the middle of the wave that takes it.
    private static let castle: SIMD2<Float> = [-0.68, 5.08], tideMiddle: SIMD2<Float> = castle + [0.08, 0.2]

    private static func tide(from inner: Float, to outer: Float) -> IslandMesh {
        var mesh = IslandMesh()
        let rings = 6, around = 48, paint = IslandPaint("#ffffff", snow: 0)
        func point(_ ring: Int, _ i: Int) -> Vec3 {
            let r = mix(inner, outer, Float(ring) / Float(rings)), a = Float(i) / Float(around) * 2 * .pi
            let edge = 1 + 0.05 * sin(a * 3 + 1) + 0.03 * sin(a * 7), x = cos(a) * 0.85 * r * edge, z = sin(a) * 0.55 * r * edge
            return [x, IslandLand.height(tideMiddle.x + x, tideMiddle.y + z) + 0.02, z]
        }
        for ring in 0..<rings { for i in 0..<around {
            mesh.polygon([point(ring, i), point(ring, i + 1), point(ring + 1, i + 1), point(ring + 1, i)], paint)
        } }
        return mesh
    }

    // MARK: Things left behind

    private enum Left: String { case snowman, puddle, angel, castle, easel, boat, lantern, leaves }
    private struct Leaving {
        var age: Float = 0
        var at: Vec3
        /// When the leaves were jumped in.
        var scattered: Float?
    }
    private var left: [Left: Leaving] = [:]

    private func leave(_ kind: Left, at spot: Vec3, turn: Float = 0) {
        clear(kind)
        left[kind] = Leaving(at: spot)
        let entity = thing(kind.rawValue)
        entity.position = spot
        entity.orientation = euler(0, turn, 0)
        entity.scale = Vec3(repeating: 0.001)
        entity.components.set(OpacityComponent(opacity: 1))
        entity.isEnabled = true
    }

    private func scatter() {
        guard let age = left[.leaves]?.age else { return }
        left[.leaves]?.scattered = age
    }

    private func clear(_ kind: Left) {
        left[kind] = nil
        things[kind.rawValue]?.isEnabled = false
        if kind == .castle { things["tide"]?.isEnabled = false }
        if kind == .snowman, left[.puddle] == nil { things["puddle"]?.isEnabled = false }
    }

    private static func pop(_ t: Float) -> Float {
        let q = clamp(t)
        return max(0.001, q * (1 + 0.45 * sin(q * .pi)))
    }

    private func updateLeft(_ dt: Float) {
        for (kind, state) in left {
            var state = state
            state.age += dt
            left[kind] = state
            let a = state.age, entity = thing(kind.rawValue)
            func size(_ s: Float) { entity.scale = Vec3(repeating: max(0.001, s)) }
            switch kind {
            case .snowman:
                let melt = 1 - smooth(20, 28, a)
                entity.scale = [1 + (1 - melt) * 0.5, max(0.01, melt), 1 + (1 - melt) * 0.5]
                for (i, ball) in entity.children.enumerated() { ball.scale = Vec3(repeating: Self.pop((a - Float(i) * 1.8) / 0.9)) }
                if a > 21 {
                    show("puddle", at: [state.at.x, IslandLand.grass + 0.035, state.at.z])
                    thing("puddle").scale = Vec3(repeating: max(0.001, smooth(21, 27, a) * (1 - smooth(29, 34, a))))
                }
                if a > 34 { clear(kind) }
            case .puddle:
                size(smooth(0, 0.8, a) * (1 - smooth(9, 12, a)))
                if a > 12 { clear(kind) }
            case .angel:
                size(1)
                entity.components.set(OpacityComponent(opacity: smooth(0.5, 3, a) * (1 - smooth(14, 22, a))))
                if a > 22 { clear(kind) }
            case .castle:
                // The tide comes up and takes it.
                let w = a - 13, gone = smooth(0.4, 1.5, w), wave = sin(.pi * clamp((w + 0.6) / 3.2))
                entity.scale = [1 + gone * 0.4, max(0.001, Self.pop(a / 4) * (1 - gone)), 1 + gone * 0.4]
                if w > -0.6 {
                    // It slides up the beach and back down under the sea.
                    let back = 0.75 * (1 - wave), middle = Self.tideMiddle
                    let drop = IslandLand.height(middle.x, middle.y) - IslandLand.height(middle.x, middle.y + 0.75)
                    show("tide", at: [middle.x, -drop * (1 - wave), middle.y + back])
                    thing("tide").components.set(OpacityComponent(opacity: smooth(0, 0.35, wave) * (1 - 0.6 * world.scene.sky.night)))
                }
                if w > 2.6 { clear(kind) }
            case .easel:
                size(Self.pop(a / 0.5) * (1 - smooth(15, 15.6, a)))
                let sizes: [SIMD2<Float>] = [[1.9, 0.85], [1.9, 0.6], [0.4, 0.4], [0.5, 0.45], [0.35, 0.7]]
                for (i, dab) in entity.children.dropFirst().enumerated() {
                    let start = 1 + Float(i) * 1.3, q = Self.pop((a - start) / 0.8)
                    dab.isEnabled = a > start
                    dab.scale = [sizes[i].x * q, sizes[i].y * q, 1]
                }
                if a > 15.6 { clear(kind) }
            case .boat:
                size(1 - smooth(10, 13, a))
                entity.position = [state.at.x + sin(a * 0.7) * 0.15, 0.05 + 0.02 * sin(a * 2.4), state.at.z + a * 0.26]
                entity.orientation = euler(0.05 * sin(a * 2), 0.3 * sin(a * 0.5), 0.1 * sin(a * 1.7))
                if a > 13 { clear(kind) }
            case .lantern:
                size(1 - smooth(13, 18, a))
                entity.position = state.at + [sin(a * 0.5) * 0.25 + a * 0.1, a * 0.24 + a * a * 0.012, a * 0.16]
                if a > 18 { clear(kind) }
            case .leaves:
                size(1)
                let since = state.scattered.map { a - $0 } ?? -1, grown = Self.pop(a / 0.8) * (1 - smooth(13, 16, a))
                for (i, leaf) in entity.children.enumerated() {
                    let n = Float(i), turn = n * 2.4, r = 0.06 * n.squareRoot(), speed = 0.5 + (n * 0.37).truncatingRemainder(dividingBy: 1) * 0.8
                    var spot = Vec3(cos(turn) * r, 0.3 * max(0, 1 - r * 1.7) * (Float(i * 7 % 10) / 10 + 0.15), sin(turn) * r)
                    if since > 0 {
                        let k = min(1, since / 1.5), wide = 1 + 1.3 * k * speed
                        spot = [spot.x * wide, max(0.02, spot.y * (1 - k) + 2.6 * speed * since * max(0, 1 - since / 1.1)), spot.z * wide]
                    }
                    leaf.position = spot
                    leaf.orientation = euler(n, n * 2, n * 3)
                    leaf.scale = Vec3(0.075, 0.014, 0.05) * max(0.001, grown)
                }
                if a > 16 { clear(kind) }
            }
        }
    }

    // MARK: Rings, drops, bubbles and notes

    /// A small thing that flies off and fades.
    private final class Bit {
        let model: ModelEntity
        var velocity = Vec3.zero
        var age: Float = .infinity, life: Float = 1, size: Float = 0.03, fall: Float = 0
        /// Rings grow, bubbles and notes swell, and everything else shrinks.
        var kind = Kind.speck
        enum Kind { case speck, ring, bubble, note, drop }
        init(_ model: ModelEntity) { self.model = model }
    }

    private var bits: [Bit.Kind: [Bit]] = [:]

    private func bit(_ kind: Bit.Kind) -> Bit {
        if let free = bits[kind]?.first(where: { $0.age >= $0.life }) { return free }
        let clear = Self.soft("#ffffff"), model: ModelEntity
        switch kind {
        case .speck, .drop: model = Self.shape(.sphere(1, clear, segments: 7), Self.flat("#ffffff"))
        case .ring: model = Self.shape(IslandMesh.torus(0.92, 0.07, clear, segments: 30, sides: 4).moved(.zero, turned: euler(.pi / 2, 0, 0)), Self.flat("#ffffff"))
        case .bubble: model = Self.shape(.sphere(1, clear, segments: 14), Self.flat("#e8f6ff", opacity: 0.38))
        case .note:
            var mesh = IslandMesh.sphere(0.034, clear, segments: 10)
            mesh.add(.cylinder(0.007, 0.007, 0.13, clear, segments: 6), at: [0.03, 0.065, 0])
            mesh.add(.box(0.05, 0.02, 0.01, clear, round: 0.003), at: [0.05, 0.125, 0])
            model = Self.shape(mesh, Self.flat("#ffffff"))
        }
        let made = Bit(model)
        made.kind = kind
        root.addChild(model)
        bits[kind, default: []].append(made)
        return made
    }

    private func toss(_ kind: Bit.Kind, at spot: Vec3, _ hex: String? = nil, velocity: Vec3 = .zero, life: Float, size: Float, fall: Float = 0) {
        let bit = bit(kind)
        if let hex { bit.model.model?.materials = [Self.flat(hex)] }
        (bit.velocity, bit.age, bit.life, bit.size, bit.fall) = (velocity, 0, life, size, fall)
        bit.model.position = spot
        bit.model.scale = Vec3(repeating: 0.001)
        bit.model.isEnabled = true
    }

    private func ring(_ at: SIMD2<Float>, _ size: Float, y: Float = 0.05) { toss(.ring, at: [at.x, y, at.y], life: 1.4, size: size) }

    private func updateBits(_ dt: Float) {
        for (i, bit) in bits.values.joined().enumerated() where bit.age < bit.life {
            bit.age += dt
            guard bit.age < bit.life else {
                bit.model.isEnabled = false
                continue
            }
            let q = bit.age / bit.life
            bit.velocity.y -= bit.fall * dt
            bit.model.position += bit.velocity * dt
            switch bit.kind {
            case .speck, .drop: bit.model.scale = Vec3(1, bit.kind == .drop ? 1.7 : 1, 1) * bit.size * max(0.01, 1 - q)
            case .ring:
                bit.model.scale = Vec3(0.05 + bit.size * q, 0.2, 0.05 + bit.size * q)
                bit.model.components.set(OpacityComponent(opacity: 0.8 * (1 - q)))
            case .bubble:
                bit.model.position.x += sin(time * 2 + Float(i)) * 0.002
                bit.model.scale = Vec3(repeating: bit.size * min(1, bit.age * 3) * (q > 0.97 ? 1.4 : 1))
            case .note:
                bit.model.position.x += cos(bit.age * 3 + Float(i)) * 0.3 * dt
                bit.model.scale = Vec3(repeating: max(0.001, sin(q * .pi) * 1.15))
                bit.model.orientation = euler(0, 0, sin(bit.age * 4) * 0.25)
            }
        }
    }

    // MARK: Watering

    private var pouring: (at: SIMD2<Float>, age: Float, landed: (() -> Void)?)?

    func pour(onto tree: SIMD2<Float>, landed: @escaping () -> Void) { pouring = (tree, 0, landed) }

    private func updatePour(_ dt: Float) {
        guard var pour = pouring else { return }
        pour.age += dt
        if pour.age > 0.45, pour.age < 2.1 {
            let from = life.tip(.can), to = Vec3(pour.at.x, IslandLand.grass + 0.05, pour.at.y)
            // Drops arc from the spout to the foot of the tree.
            for _ in 0..<2 {
                let a = Float.random(in: 0...(2 * .pi)), end = mix(from, to, 0.72) + [cos(a) * 0.13, 0, sin(a) * 0.13], t: Float = 0.42
                var velocity = (end - from) / t
                velocity.y = (to.y - from.y) / t + 0.5 * 6 * t
                toss(.drop, at: from, "#8fd4ea", velocity: velocity, life: t, size: 0.024, fall: 6)
            }
        }
        if pour.age > 1.6, let landed = pour.landed {
            pour.landed = nil
            sparkle(pour.at)
            landed()
        }
        pouring = pour.age > 2.7 ? nil : pour
    }

    /// Small lights around something that just grew.
    func sparkle(_ at: SIMD2<Float>, y: Float = 1, wide: Float = 0.6) {
        for i in 0..<22 {
            let a = Float(i) * 2.4, u = 1 - 2 * (Float(i) + 0.5) / 22, r = max(0, 1 - u * u).squareRoot()
            let out = Vec3(cos(a) * r, u * 0.8, sin(a) * r)
            toss(.speck, at: [at.x, IslandLand.grass + y, at.y] + out * wide, i % 3 == 0 ? "#fff6dc" : "#ffd86b", velocity: out * 0.8 + [0, 0.25, 0], life: 1.3, size: 0.05)
        }
    }

    // MARK: Every frame

    func update(_ dt: Float) {
        if let now { play(now, life.isWalking ? 0 : life.spent, dt) }
        if isFree { freeFor += dt }
        updateLeft(dt)
        updateBits(dt)
        updatePour(dt)
    }

    /// True once every `gap` seconds.
    private func every(_ gap: Float) -> Bool {
        guard time - beat > gap else { return false }
        beat = time
        return true
    }

    private func rope(_ a: Vec3, _ b: Vec3, sag: Float) {
        let line = thing("line"), n = line.children.count
        line.isEnabled = true
        func point(_ i: Int) -> Vec3 {
            let u = Float(i) / Float(n)
            return mix(a, b, u) - [0, sag * sin(u * .pi), 0]
        }
        for (i, piece) in line.children.enumerated() {
            let from = point(i), to = point(i + 1), along = to - from, far = max(0.001, simd_length(along))
            piece.position = (from + to) / 2
            piece.orientation = simd_quatf(from: [0, 1, 0], to: along / far)
            piece.scale = [1, far, 1]
        }
    }

    private func play(_ activity: IslandActivity, _ u: Float, _ dt: Float) {
        let t = time, y = IslandLand.grass, at = life.at, isHere = !life.isWalking
        func random(_ range: ClosedRange<Float>) -> Float { .random(in: range) }
        switch activity {
        case .butterflies:
            let fly = thing("butterfly"), flap = sin(t * 22) * 0.9
            for (i, wing) in fly.children.prefix(2).enumerated() { wing.orientation = euler(0, 0, (i == 0 ? -1 : 1) * flap) }
            if isFree {
                let up = freeFor * 0.72
                fly.isEnabled = true
                fly.position = [at.x + sin(t * 2) * 0.4 + up * 0.6, y + 0.75 + up, at.y + 0.35 + cos(t * 1.7) * 0.3]
            } else {
                let spot = life.ahead(0.75, sin(t * 2.6) * 0.3), to = Vec3(spot.x, y + 0.85 + sin(t * 4.1) * 0.16, spot.y)
                fly.position = fly.isEnabled || life.act == .swing ? mix(fly.position, to, 1 - exp(-dt * 8)) : to
                fly.isEnabled = !(life.act == .swing && isHere && u > 0.45)
            }
            fly.orientation = euler(0, life.facing + sin(t * 2) * 0.5, 0)
        case .fishing:
            let isOn = life.act == .fish && isHere, bobber = thing("bobber")
            bobber.isEnabled = isOn
            thing("line").isEnabled = isOn
            guard isOn else { return }
            let cast = smooth(0.5, 1.2, u), spot = life.ahead(0.5 + 1.35 * cast, 0.05), tug = u > 5.6 ? -0.07 - 0.03 * sin(u * 30) : 0.02 * sin(t * 2.5)
            bobber.position = [spot.x, 0.05 + tug + (1 - cast) * 0.8 + sin(cast * .pi) * 0.5, spot.y]
            rope(life.tip(.rod), bobber.position, sag: u > 5.6 ? 0.012 : 0.12)
            if cast == 1, !hasSplashed {
                hasSplashed = true
                ring(spot, 0.35)
            }
            if u > 5.6, every(0.25) { ring(spot, 0.45) }
        case .rocks:
            let q = u.truncatingRemainder(dividingBy: 3.8) - 1.05, stone = thing("stone")
            stone.isEnabled = life.act == .toss && isHere && q > 0 && q < 2.1
            guard stone.isEnabled else {
                count = 0
                return
            }
            let hop = q / 0.42, spot = life.ahead(0.35 + q * 2.3, 0.1)
            stone.position = [spot.x, 0.06 + abs(sin(hop * .pi)) * 0.34 * max(0.1, 1 - q / 2), spot.y]
            stone.orientation = euler(0, q * 20, 0)
            if Int(hop) > count {
                count = Int(hop)
                ring(spot, 0.3)
            }
        case .mowing:
            guard life.isWalking, every(0.06) else { return }
            let spot = life.ahead(0.42, 0.16), f = life.facing
            toss(.speck, at: [spot.x, y + 0.1, spot.y], ["#8fbf62", "#a9d27c", "#79aa52"].randomElement(), velocity: [random(-0.3...0.3) + cos(f) * 0.8, random(0.7...1.3), random(-0.3...0.3) - sin(f) * 0.8], life: 0.8, size: 0.024, fall: 3)
        case .bubbles:
            guard life.act == .bubbles, isHere, u > 0.7, every(0.42) else { return }
            let spot = life.ahead(0.32, 0.03)
            toss(.bubble, at: [spot.x, y + 0.72, spot.y], velocity: [random(0.05...0.3), random(0.12...0.3), random(0.02...0.2)], life: 4.6, size: random(0.035...0.085))
        case .ukulele:
            guard life.act == .ukulele, isHere, every(0.8) else { return }
            toss(.note, at: [at.x + random(-0.25...0.25), y + 0.75, at.y + 0.2], ["#d9705f", "#5a7b6d", "#4a5a80", "#c9893a", "#8b6b85"].randomElement(), velocity: [0, 0.31, 0], life: 2.6, size: 1)
        case .swimming:
            let height = IslandLand.height(at.x, at.y)
            if height < -0.1, every(0.7) { ring(at, 0.75) }
            if life.act == .shake, isHere, every(0.05) { toss(.speck, at: [at.x, height + 0.6, at.y], "#d6f1f6", velocity: [random(-1.2...1.2), random(0.3...1.2), random(-1.2...1.2)], life: 0.6, size: 0.02, fall: 3) }
        case .puddles:
            guard life.act == .jump, isHere else { return }
            let landing = Int(u * 4.2 / .pi)
            guard landing != count else { return }
            count = landing
            guard landing > 0 else { return }
            ring(at, 0.6, y: y + 0.045)
            for i in 0..<9 { toss(.speck, at: [at.x, y + 0.05, at.y], "#cfe9f5", velocity: [cos(Float(i) * 0.7) * 1.1, random(1...1.8), sin(Float(i) * 0.7) * 1.1], life: 0.6, size: 0.024, fall: 5) }
        case .cocoa:
            let steam = thing("steam")
            steam.isEnabled = life.act == .cocoa && isHere
            guard steam.isEnabled else { return }
            let cup = life.tip(.cocoa)
            for (i, puff) in steam.children.enumerated() {
                let q = (t * 0.6 + Float(i) / 3).truncatingRemainder(dividingBy: 1)
                puff.position = cup + [sin(q * 5 + Float(i)) * 0.02, 0.02 + q * 0.22, 0]
                puff.scale = Vec3(repeating: 0.6 + q)
                puff.components.set(OpacityComponent(opacity: 0.45 * (1 - q)))
            }
        case .kite:
            let isOn = life.act == .kite && isHere, kite = thing("kite")
            kite.isEnabled = isOn
            thing("line").isEnabled = isOn
            guard isOn else { return }
            let q = smooth(0, 2.5, u) * (1 - smooth(10, 11, u))
            kite.position = [at.x + (1.15 + 0.35 * sin(t * 0.9)) * q, y + 0.8 + (1.75 + 0.2 * sin(t * 1.7)) * q, at.y + 0.5 * q]
            kite.scale = Vec3(repeating: 0.3 + 0.7 * q)
            kite.orientation = euler(0, 0, -0.35 + 0.22 * sin(t * 1.9))
            for (i, bow) in kite.children.dropFirst(2).enumerated() { bow.position = [sin(t * 5 - Float(i) * 0.9) * 0.06 * Float(i + 1), -0.5 - Float(i) * 0.13, 0] }
            rope(life.tip(), kite.position, sag: 0.22 * q)
        case .stars:
            let q = (u - 2).truncatingRemainder(dividingBy: 3.4) / 0.8, streak = thing("streak")
            streak.isEnabled = life.act == .lie && u > 2 && q > 0 && q < 1
            guard streak.isEnabled else { return }
            let i = Float(Int((u - 2) / 3.4))
            streak.components.set(OpacityComponent(opacity: sin(q * .pi)))
            streak.position = [4 + i * 3 - q * 7, 9.5 - q * 1.8 + i * 0.6, -16]
            streak.orientation = euler(0, 0, 0.25)
        case .marshmallows:
            if !world.scene.has(.fire) {
                let camp = thing("camp")
                camp.isEnabled = true
                camp.findEntity(named: "flame")?.scale = [1, 1.7 + 0.25 * sin(t * 9), 1]
            }
            life.toast(life.act == .roast && isHere ? smooth(2, 9, u) : life.act == .eat ? 1 : 0)
            if life.act == .roast, isHere, every(0.3) { toss(.speck, at: [-1.6 + random(-0.08...0.08), y + 0.35, 2.5], "#ffb45a", velocity: [random(-0.1...0.1), random(0.5...0.9), 0], life: 1.2, size: 0.012) }
        case .fireflies:
            let swarm = thing("fireflies"), wasOn = swarm.isEnabled
            swarm.isEnabled = true
            for (i, fly) in swarm.children.enumerated() {
                let n = Float(i), a = n * 2.4 + t * 0.7
                if freeFor > 1 {
                    let q = freeFor - 1
                    fly.position = [at.x + cos(a) * (0.1 + q * 0.4), y + 0.6 + q * 0.35 + 0.05 * n, at.y + 0.25 + sin(a) * (0.1 + q * 0.35)]
                } else if life.act == .reach && isHere || isFree {
                    let jar = life.tip(.jar), to = jar + [cos(a) * 0.035, 0.02 * sin(a * 2), sin(a) * 0.035]
                    fly.position = mix(fly.position, to, 1 - exp(-dt * (isFree || u > n * 0.35 ? 12 : 0.6)))
                } else {
                    let spot = life.ahead(0.8, sin(a) * 0.5), to = Vec3(spot.x + cos(a) * 0.25, y + 0.7 + 0.3 * sin(t * 1.3 + n), spot.y)
                    fly.position = wasOn ? mix(fly.position, to, 1 - exp(-dt * 5)) : to
                }
            }
        case .benchReading, .grassReading, .painting, .clouds, .sandcastle, .sunbathing, .paperBoat, .snowman, .snowAngel, .snowflakes, .leaves, .lantern: break
        }
    }
}
