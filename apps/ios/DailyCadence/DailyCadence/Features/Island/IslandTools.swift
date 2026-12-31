import RealityKit
import simd

/// Things the little person carries.
@MainActor
struct IslandTool {
    enum Kind: CaseIterable { case can, hammer, bell, lamp, net, rod, stick, brush, wand, cocoa, jar, fish, mower, ukulele, book, umbrella }

    let root = Entity()
    /// The end that matters: a spout, a hook, the rim of a cup.
    let tip = Entity()
    /// Held in front with both hands, so it moves with the body and not an arm.
    var isTwoHanded = false
    /// The marshmallow on a stick, which comes off to be eaten.
    var treat: ModelEntity?
    var handle: ModelEntity?

    init(_ kind: Kind, _ look: IslandLook, in world: IslandWorld) {
        func soft(_ hex: String) -> IslandPaint { IslandPaint(hex, snow: 0) }
        let wood = soft("#b98559"), steel = soft("#8b949b"), dark = soft("#3b332e"), cream = soft("#f7efe2")
        var mesh = IslandMesh(), glow = IslandMesh(), glass = IslandMesh(), tipAt = Vec3.zero
        /// A stick along the way the hand points.
        func rod(_ length: Float, _ r: Float, _ paint: IslandPaint) -> IslandMesh {
            IslandMesh.cylinder(r, r * 1.3, length, paint, segments: 8).moved([0, 0, length / 2 - 0.05], turned: euler(.pi / 2, 0, 0))
        }
        switch kind {
        case .can:
            let body = soft("#e8b86b"), trim = soft("#c9893a")
            mesh.add(.cylinder(0.085, 0.095, 0.14, body, segments: 20), at: [0, -0.06, 0.03])
            mesh.add(.cylinder(0.013, 0.024, 0.2, body, segments: 10), at: [0, -0.03, 0.17], turned: euler(0.85, 0, 0))
            mesh.add(.cylinder(0.042, 0.02, 0.035, trim), at: [0, 0.035, 0.245], turned: euler(0.85, 0, 0))
            mesh.add(.torus(0.062, 0.011, trim, arc: 3.6, segments: 20), at: [0, 0.03, -0.02], turned: euler(0, .pi / 2, 0))
            tipAt = [0, 0.05, 0.26]
        case .hammer:
            mesh.add(.cylinder(0.014, 0.014, 0.24, wood, segments: 8), at: [0, 0, 0.1], turned: euler(.pi / 2, 0, 0))
            mesh.add(.box(0.05, 0.13, 0.055, steel, round: 0.012), at: [0, 0, 0.22])
            tipAt = [0, -0.06, 0.24]
        case .bell:
            mesh.add(.cylinder(0.014, 0.014, 0.15, steel, segments: 8), turned: euler(0, 0, .pi / 2))
            for s in [-1, 1] as [Float] { mesh.add(.cylinder(0.05, 0.05, 0.04, dark, segments: 16), at: [s * 0.085, 0, 0], turned: euler(0, 0, .pi / 2)) }
        case .lamp:
            glow = IslandMesh.box(0.075, 0.09, 0.075, cream, round: 0.014).moved([0, -0.12, 0])
            mesh.add(.cone(0.065, 0.05, dark, segments: 4), at: [0, -0.05, 0])
        case .net:
            mesh.add(rod(0.5, 0.012, wood))
            mesh.add(.torus(0.115, 0.009, wood), at: [0, 0, 0.56], turned: euler(.pi / 2, 0, 0))
            glass = IslandMesh.lathe([[0.005, -0.24], [0.06, -0.12], [0.112, 0]], cream).moved([0, 0, 0.56])
            (mesh, glass) = (mesh.moved(.zero, turned: euler(0.45, 0, 0)), glass.moved(.zero, turned: euler(0.45, 0, 0)))
        case .rod:
            mesh.add(rod(0.95, 0.009, wood))
            mesh.add(.sphere(0.022, steel, segments: 8), at: [0.02, 0, 0.1])
            mesh = mesh.moved(.zero, turned: euler(0.5, 0, 0))
            tipAt = euler(0.5, 0, 0).act([0, 0, 0.9])
        case .stick, .cocoa, .umbrella, .mower, .ukulele, .book: break
        case .brush:
            mesh.add(rod(0.2, 0.009, wood))
            mesh.add(.sphere(0.018, soft("#4a5a80"), segments: 8), at: [0, 0, 0.16])
            mesh = mesh.moved(.zero, turned: euler(0.5, 0, 0))
        case .wand:
            mesh.add(rod(0.13, 0.006, soft("#d98c86")))
            mesh.add(.torus(0.036, 0.006, soft("#d98c86"), segments: 18, sides: 6), at: [0, 0, 0.15])
            mesh = mesh.moved(.zero, turned: euler(0.5, 0, 0))
        case .jar:
            glass = IslandMesh.cylinder(0.055, 0.055, 0.11, cream, segments: 18).moved([0, 0, 0.06])
            mesh.add(.cylinder(0.05, 0.05, 0.02, wood, segments: 18), at: [0, 0.06, 0.06])
            tipAt = [0, 0, 0.06]
        case .fish:
            let skin = soft(["#6fa8c9", "#e58f70", "#8b6b85", "#d9b04a"].randomElement() ?? "#6fa8c9")
            mesh.add(.sphere(0.075, skin, scale: [1.5, 0.85, 0.55], segments: 18), at: [0, 0.02, 0.1])
            mesh.add(IslandMesh.cone(0.055, 0.08, skin, segments: 4).moved(.zero, scale: [1, 1, 0.4]), at: [0.13, 0.02, 0.1], turned: euler(0, 0, .pi / 2))
            mesh.add(.sphere(0.011, dark, segments: 8), at: [-0.07, 0.035, 0.135])
        }

        let held = Entity()
        root.addChild(held)
        func put(_ model: ModelEntity?) { if let model { held.addChild(model) } }

        switch kind {
        case .stick:
            handle = world.soft(rod(0.52, 0.008, wood))
            treat = world.soft(.box(0.06, 0.06, 0.075, soft("#fff8ee"), round: 0.02))
            treat?.position = [0, 0, 0.47]
            put(handle)
            put(treat)
            held.orientation = euler(0.3, 0, 0)
        case .cocoa:
            isTwoHanded = true
            let red = soft("#c8553d")
            var cup = IslandMesh.cylinder(0.048, 0.042, 0.085, red, segments: 18)
            cup.add(.cylinder(0.042, 0.042, 0.006, soft("#6b3f28"), segments: 18), at: [0, 0.042, 0])
            cup.add(.torus(0.026, 0.008, red, segments: 14, sides: 6), at: [0.055, 0, 0])
            cup.add(.box(0.022, 0.014, 0.022, cream, round: 0.005), at: [0.01, 0.048, 0.005])
            put(world.soft(cup))
            held.orientation = euler(0, -1.1, 0)
            held.scale = Vec3(repeating: 1.12)
            tipAt = [0, 0.05, 0]
        case .umbrella:
            isTwoHanded = true
            var shade = IslandMesh.dome(0.4, IslandPaint(look.topColor, snow: 0.6), scale: [1, 0.8, 1], to: 1.05).moved([0, 0.78, 0])
            shade.add(.cylinder(0.01, 0.01, 0.82, wood, segments: 8), at: [0, 0.68, 0])
            put(world.soft(shade))
            held.position = [0.17, 0.12, 0.1]
        case .mower:
            isTwoHanded = true
            let red = soft("#c8553d")
            var body = IslandMesh.box(0.24, 0.11, 0.28, red, round: 0.04).moved([0, 0.1, 0.4])
            body.add(.box(0.12, 0.07, 0.12, dark, round: 0.03), at: [0, 0.18, 0.4])
            for s in [-1, 1] as [Float] {
                for z in [0.3, 0.5] as [Float] { body.add(.cylinder(0.045, 0.045, 0.03, dark, segments: 16), at: [s * 0.13, 0.045, z], turned: euler(0, 0, .pi / 2)) }
                body.add(.cylinder(0.009, 0.009, 0.42, steel, segments: 6), at: [s * 0.08, 0.26, 0.2], turned: euler(-0.85, 0, 0))
            }
            body.add(.cylinder(0.012, 0.012, 0.2, dark, segments: 8), at: [0, 0.395, 0.045], turned: euler(0, 0, .pi / 2))
            put(world.soft(body))
            held.position.z = 0.14
        case .ukulele:
            isTwoHanded = true
            let warm = soft("#c98d4f")
            var body = IslandMesh()
            for (x, r) in [(-0.06, 0.085), (0.035, 0.066)] as [(Float, Float)] { body.add(.cylinder(r, r, 0.05, warm, segments: 24), at: [x, 0, 0], turned: euler(.pi / 2, 0, 0)) }
            body.add(.cylinder(0.026, 0.026, 0.004, dark, segments: 16), at: [0, 0, 0.027], turned: euler(.pi / 2, 0, 0))
            body.add(.box(0.2, 0.026, 0.022, wood, round: 0.006), at: [0.17, 0, 0.012])
            body.add(.box(0.05, 0.042, 0.022, dark, round: 0.008), at: [0.285, 0, 0.012])
            put(world.soft(body))
            held.position = [-0.02, 0.33, 0.185]
            held.orientation = euler(0, 0, 0.32)
        case .book:
            isTwoHanded = true
            var body = IslandMesh()
            for s in [-1, 1] as [Float] {
                body.add(.box(0.11, 0.15, 0.014, cream, round: 0.005), at: [s * 0.054, 0, 0.006], turned: euler(0, s * -0.28, 0))
                body.add(.box(0.118, 0.16, 0.012, soft("#3e4a64"), round: 0.005), at: [s * 0.056, 0, -0.006], turned: euler(0, s * -0.28, 0))
            }
            put(world.soft(body))
            held.position = [0, 0.33, 0.235]
            held.orientation = euler(-0.95, 0, 0)
        default:
            put(world.soft(mesh))
            put(world.glowing(glow))
            put(world.glassy(glass))
        }
        if kind == .fish { held.position = [0.045, 0, -0.042] }
        tip.position = tipAt
        root.addChild(tip)
        root.isEnabled = false
    }
}
