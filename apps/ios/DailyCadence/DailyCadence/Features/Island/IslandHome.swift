import simd

/// The cottage, the little boat and the clouds.
nonisolated enum IslandHome {
    static let at = Vec3(-1.55, IslandLand.grass - 0.02, -1.35)
    static let turned = simd_quatf(angle: facing, axis: [0, 1, 0])
    static let scale: Float = 1.08
    static let chimney = at + turned.act(Vec3(0.62, 2.55, -0.35) * scale)
    static let porch = at + turned.act(Vec3(-0.6, 1, 1.6) * scale)

    /// The cottage in two parts: what's solid, and what's lit from inside.
    static func cottage(_ style: IslandStyle) -> (solid: IslandMesh, glow: IslandMesh) {
        var mesh = IslandMesh(), glow = IslandMesh()
        let trim = IslandPaint(style.trim, snow: 0.7), wood = IslandPaint(style.wood[2]), stone = IslandPaint("#c9b8a2"), lit = IslandPaint("#ffffff", snow: 0)
        mesh.add(.extruded([[-1.05, 0], [1.05, 0], [1.05, 1.07], [0, 2.01], [-1.05, 1.07]], depth: 1.6, IslandPaint("#fbf1de", snow: 0.2)), at: [0, 0, -0.8])
        mesh.add(.box(2.25, 0.22, 1.75, stone, round: 0.06), at: [0, 0.06, 0])

        // The roof, tile by tile.
        let slope = atan2(Float(0.9), 1), length: Float = 1.68
        let tile = style.roof.map { IslandMesh.cylinder(0.135, 0.135, 0.05, IslandPaint($0), segments: 14) }
        for side in [-1, 1] as [Float] {
            mesh.add(.box(length, 0.07, 1.95, IslandPaint(style.roof[1], shade: 0.75), round: 0.03), at: [side * 0.62, 1.52, 0], turned: euler(0, 0, -side * slope))
            for i in 0..<9 {
                for j in 0..<9 {
                    let u = (Float(i) + 0.35) / 9 * length, across = side * (0.02 + u * cos(slope)), z = -0.95 + (Float(j) + (i % 2 == 1 ? 0.5 : 0)) * 0.228
                    guard z <= 1.02 else { continue }
                    mesh.add(tile[(i * 3 + j * 5) % 4], at: [across + side * 0.03, 2.14 - u * sin(slope), z], turned: euler(0, 0, -side * (slope - 0.13)))
                }
            }
        }
        mesh.add(.cylinder(0.085, 0.085, 2, IslandPaint(style.roof[1], shade: 0.92), segments: 12), at: [0, 2.17, 0], turned: euler(.pi / 2, 0, 0))
        mesh.add(.box(0.34, 0.85, 0.34, IslandPaint("#d8c3a8"), round: 0.04), at: [0.62, 2.0, -0.35])
        mesh.add(.box(0.44, 0.12, 0.44, IslandPaint("#b99c7d"), round: 0.04), at: [0.62, 2.43, -0.35])

        // The door and its step.
        func arch(_ w: Float, _ h: Float) -> [SIMD2<Float>] { [[-w, 0], [w, 0]] + (0...14).map { let a = Float($0) / 14 * .pi; return [cos(a) * w, h + sin(a) * w] } }
        mesh.add(.extruded(arch(0.33, 0.58), depth: 0.06, trim), at: [-0.38, 0.1, 0.8])
        mesh.add(.extruded(arch(0.262, 0.56), depth: 0.06, IslandPaint(style.door, snow: 0)), at: [-0.38, 0.1, 0.84])
        mesh.add(.sphere(0.035, IslandPaint("#e8b86b", snow: 0), segments: 10), at: [-0.2, 0.5, 0.92])
        glow.add(.disc(0.1, lit), at: [-0.38, 0.74, 0.906])
        mesh.add(.box(0.8, 0.1, 0.36, stone, round: 0.04), at: [-0.38, 0.02, 1.06])

        // Windows in front and on the side, and a round one under the roof.
        for (x, y, z, turn) in [(0.42, 0.72, 0.82, 0), (1.07, 0.7, 0, Float.pi / 2)] as [(Float, Float, Float, Float)] {
            let q = euler(0, turn, 0)
            func put(_ part: IslandMesh, _ offset: Vec3) { mesh.add(part, at: Vec3(x, y, z) + q.act(offset), turned: q) }
            put(.box(0.6, 0.56, 0.08, trim, round: 0.03), .zero)
            put(.box(0.03, 0.44, 0.03, trim, round: 0.008), [0, 0, 0.05])
            put(.box(0.48, 0.03, 0.03, trim, round: 0.008), [0, 0, 0.05])
            var pane = IslandMesh()
            pane.polygon([[-0.23, -0.21, 0], [0.23, -0.21, 0], [0.23, 0.21, 0], [-0.23, 0.21, 0]], lit)
            glow.add(pane, at: Vec3(x, y, z) + q.act([0, 0, 0.046]), turned: q)
        }
        mesh.add(.torus(0.19, 0.04, trim), at: [0, 1.42, 0.81])
        glow.add(.disc(0.18, lit), at: [0, 1.42, 0.812])

        // A flower box and a lamp by the door.
        mesh.add(.box(0.62, 0.13, 0.17, wood, round: 0.03), at: [0.42, 0.37, 0.93])
        for i in 0..<9 {
            mesh.add(.sphere(0.05, IslandPaint(["#e98d86", "#fff3ea", "#e8b86b"][i % 3]), segments: 9), at: [0.42 + Float(i - 4) * 0.062, 0.49 + Float(i % 2) * 0.05, 0.95 + Float(i % 3) * 0.025])
        }
        glow.add(.sphere(0.065, lit, segments: 12), at: [-0.84, 0.92, 0.93])
        mesh.add(.box(0.05, 0.05, 0.16, wood, round: 0.015), at: [-0.84, 1.02, 0.87])
        return (mesh, glow)
    }

    /// A spot on the roof: across from the ridge, and along it.
    static func onRoof(_ across: Float, _ along: Float) -> Vec3 {
        at + turned.act(Vec3(across, across == 0 ? 2.265 : 2.215 - abs(across) * 0.9, along) * scale)
    }

    /// Which way the front of the house looks.
    static let facing: Float = 0.3
    /// Where to jump onto the roof from, clear of the bush at the side.
    static let jumpFrom = SIMD2<Float>(0.72, -1.0)

    static let boatAt = Vec3(-3.0, 0.27, 6.35)

    static func boat(_ style: IslandStyle) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.add(IslandPieces.bowl([0.75, 0.34, 0.36], IslandPaint("#c4704c")))
        mesh.add(.box(0.16, 0.04, 0.62, IslandPaint("#e3c79c"), round: 0.015), at: [0, -0.03, 0])
        mesh.add(.torus(1, 0.06, IslandPaint(style.trim), segments: 40), turned: euler(.pi / 2, 0, 0), scale: [0.75, 0.36, 0.6])
        mesh.add(.cylinder(0.025, 0.03, 1.25, IslandPaint(style.wood[2]), segments: 8), at: [0.08, 0.55, 0])
        let sail: [SIMD2<Float>] = (0...10).map { i in
            let t = Float(i) / 10
            return [2 * t * (1 - t) * 0.75, 2 * t * (1 - t) * 0.2 + t * t]
        }
        mesh.add(.extruded(sail, depth: 0.015, IslandPaint("#fff8ea")), at: [0.12, 0.17, 0])
        return mesh
    }

    static func cloud() -> IslandMesh {
        var mesh = IslandMesh()
        for (x, y, r) in [(0, 0, 0.95), (0.95, -0.18, 0.68), (-0.95, -0.2, 0.7), (0.42, 0.38, 0.66), (-1.65, -0.4, 0.4), (1.6, -0.38, 0.4)] as [(Float, Float, Float)] {
            mesh.add(.sphere(r, IslandPaint("#ffffff", snow: 0), scale: [1, 0.72, 1], segments: 20), at: [x, y, 0])
        }
        return mesh
    }

    static let cloudSpots: [SIMD4<Float>] = [[-8, 6.6, -9, 1], [6, 7.8, -12, 1.25], [0, 9.4, -15, 1.1], [13, 6.8, -9, 0.8], [-15, 8.2, -13, 1.2]]
}
