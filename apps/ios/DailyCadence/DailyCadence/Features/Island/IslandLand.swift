import simd

/// The shape of the island: where the shore runs, how high the ground is, and
/// the meshes for grass, sand and sea.
nonisolated enum IslandLand {
    /// How high the grass is.
    static let grass: Float = 0.62
    static let islet = SIMD2<Float>(9.15, -0.9)
    static let extra = SIMD2<Float>(-7.3, 1.3)
    static let hill = SIMD2<Float>(0.1, -6)
    private static let hillRadius: Float = 2.7, hillHeight: Float = 1.15

    /// One round patch of land with an uneven shore.
    struct Patch {
        var center: SIMD2<Float>
        var grass: Float
        var sand: Float
        /// Which uneven outline.
        var shape: Float
        /// A hair lower than its neighbor, so overlapping grass doesn't flicker.
        var drop: Float = 0
    }

    static let main = Patch(center: .zero, grass: 4.75, sand: 5.75, shape: 0)
    static let meadow = [
        Patch(center: [-3, -4.2], grass: 4, sand: 4.75, shape: 6, drop: 0.012),
        Patch(center: [2.3, -5], grass: 4, sand: 4.75, shape: 1, drop: 0.02),
    ]
    static let isletPatch = Patch(center: islet, grass: 1.75, sand: 2.1, shape: 2)
    static let extraPatch = Patch(center: extra, grass: 3.3, sand: 3.9, shape: 4, drop: 0.008)

    static func outline(_ angle: Float, _ k: Float) -> Float {
        let slow: Float = 0.075 * sin(2 * angle + 1 + k)
        let mid: Float = 0.05 * sin(3 * angle + 2 + k)
        return 1 + slow + mid + 0.025 * sin(5 * angle + k)
    }

    /// How far a point is from a patch's shore; negative on land.
    static func shore(_ x: Float, _ z: Float, _ patch: Patch, scale: Float = 1) -> Float {
        let dx = x - patch.center.x, dz = z - patch.center.y
        return hypot2(dx, dz) - patch.sand * scale * outline(atan2(dz, dx), patch.shape)
    }

    /// How far a point is from the nearest shore.
    static func shore(_ x: Float, _ z: Float, islet: Bool, extra: Float) -> Float {
        var d = shore(x, z, main)
        for patch in meadow { d = min(d, shore(x, z, patch)) }
        if islet { d = min(d, shore(x, z, isletPatch)) }
        if extra > 0.02 { d = min(d, shore(x, z, extraPatch, scale: extra)) }
        return d
    }

    /// How much the hill at the back lifts a point above the grass.
    static func rise(_ x: Float, _ z: Float) -> Float {
        hillHeight * (1 - smooth(0, 1, hypot2(x - hill.x, z - hill.y) / hillRadius))
    }

    /// The ground on the first island and its beach, then the sea floor.
    static func height(_ x: Float, _ z: Float) -> Float {
        let o = outline(atan2(z, x), 0), r = hypot2(x, z), g = r / (4.75 * o), s = r / (5.75 * o)
        let beach: [(Float, Float)] = [(0.82, 0.2), (0.94, 0.08), (1, -0.03), (1.08, -0.2), (1.16, -0.3)]
        var y = beach[0].1
        for i in 1..<beach.count where s > beach[i - 1].0 {
            y = mix(beach[i - 1].1, beach[i].1, clamp((s - beach[i - 1].0) / (beach[i].0 - beach[i - 1].0)))
        }
        return grass + (y - grass) * smooth(0.97, 1.04, g)
    }

    // MARK: Ground

    private static let grassPaints = [IslandPaint("#8fbf62"), IslandPaint("#79aa52"), IslandPaint("#c39a6b"), IslandPaint("#a87f55")]
    private static let sandPaints = [IslandPaint("#f2dcae", snow: 0.55), IslandPaint("#ecd09a", snow: 0.55), IslandPaint("#d8c08c", snow: 0.55)]

    /// A ring of the ground's cross section: how far out, a nudge in meters,
    /// how high, and which paint reaches it.
    private typealias Ring = (out: Float, nudge: Float, y: Float, paint: Int)

    private static func ground(_ radius: Float, _ rings: [Ring], _ paints: [IslandPaint], shape: Float) -> IslandMesh {
        let around = 120
        var at: [[Vec3]] = []
        for ring in rings {
            at.append((0...around).map { j in
                let a = -Float(j) / Float(around) * 2 * .pi
                let r = max(0, ring.out * radius * outline(a, shape) + ring.nudge)
                let x = cos(a) * r, z = sin(a) * r
                let roll: Float = ring.paint == 0 ? 0.1 * sin(x * 0.9 + 1) * cos(z * 0.8) * (1 - ring.out) : 0
                return [x, ring.y + roll, z]
            })
        }
        func normal(_ i: Int, _ j: Int) -> Vec3 {
            guard at[i][j].x != 0 || at[i][j].z != 0 else { return [0, 1, 0] }
            let out = at[min(rings.count - 1, i + 1)][j] - at[max(0, i - 1)][j]
            let along = at[i][j == around ? 1 : j + 1] - at[i][j == 0 ? around - 1 : j - 1]
            return simd_cross(out, along)
        }
        var mesh = IslandMesh()
        for i in 1..<rings.count {
            mesh.grid(rows: 1, columns: around, paints[rings[i].paint]) { row, j in (at[i - 1 + row][j], normal(i - 1 + row, j)) }
        }
        return mesh
    }

    static func land(_ patch: Patch) -> IslandMesh {
        let h = grass - patch.drop
        var mesh = ground(patch.grass, [
            (0, 0, h, 0), (0.25, 0, h, 0), (0.5, 0, h, 0), (0.75, 0, h, 0), (1, -0.32, h, 0), (1, -0.18, h - 0.02, 0),
            (1, -0.07, h - 0.08, 0), (1, 0, h - 0.19, 1), (1, 0.015, h - 0.27, 1), (1, -0.05, h - 0.3, 2),
            (1, -0.04, h - 0.45, 2), (1, 0.02, h - 0.75, 3),
        ], grassPaints, shape: patch.shape)
        let low = patch.drop
        mesh.add(ground(patch.sand, [
            (0, 0, 0.1 - low, 0), (0.6, 0, 0.24 - low, 0), (0.82, 0, 0.2 - low, 0), (0.94, 0, 0.08 - low, 1),
            (1, 0, -0.03 - low, 1), (1.1, 0, -0.3, 2), (1.25, 0, -0.8, 2),
        ], sandPaints, shape: patch.shape))
        mesh.add(speckles(patch))
        return mesh
    }

    static func hillMesh() -> IslandMesh {
        ground(hillRadius, [0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.02].map { q in
            (q, 0, hillHeight * (1 - smooth(0, 1, q)) - (q > 1 ? 0.06 : 0), 0)
        }, grassPaints, shape: 1)
    }

    /// Soft leaf shapes in the grass and grains in the sand.
    private static func speckles(_ patch: Patch) -> IslandMesh {
        var mesh = IslandMesh(), random = IslandRandom(Int(patch.shape) + 3)
        let light = IslandPaint("#99c86d"), dark = IslandPaint("#86b659"), grains = [IslandPaint("#fbebc6", snow: 0.55), IslandPaint("#dfc692", snow: 0.55)]
        let step: Float = 0.45, reach = Int(patch.grass / step) + 1
        for i in -reach...reach {
            for j in -reach...reach {
                let x = (Float(i) + (j % 2 == 0 ? 0 : 0.5)) * step, z = Float(j) * step, r = hypot2(x, z)
                guard r < patch.grass * outline(atan2(z, x), patch.shape) - 0.42 else { continue }
                let out = r / (patch.grass * outline(atan2(z, x), patch.shape))
                let roll: Float = 0.1 * sin(x * 0.9 + 1) * cos(z * 0.8) * (1 - out)
                let turn = euler(0, Float((i * 5 + j * 3) % 6), 0)
                let shape: [Vec3] = [[0, 0, 0.12], [0.055, 0, 0.04], [0.055, 0, -0.04], [0, 0, -0.12], [-0.055, 0, -0.04], [-0.055, 0, 0.04]]
                mesh.polygon(shape.map { turn.act($0) + [x, grass - patch.drop + roll + 0.006, z] }, (i + j) % 2 == 0 ? light : dark)
            }
        }
        for _ in 0..<Int(patch.sand * 45) {
            let a = random.next(0...(2 * .pi)), q = random.next(0.84...0.97), r = q * patch.sand * outline(a, patch.shape), s = random.next(0.012...0.026)
            let y = q < 0.94 ? mix(0.2, 0.08, clamp((q - 0.82) / 0.12)) : mix(0.08, -0.03, (q - 0.94) / 0.06)
            let slope: Float = -(0.12 / (0.12 * patch.sand))
            let corners: [Vec3] = (0..<5).map { k in
                let b = -Float(k) * 1.2566, dx = cos(b) * s, dz = sin(b) * s
                return [cos(a) * r + dx, y - patch.drop + 0.007 + slope * (dx * cos(a) + dz * sin(a)), sin(a) * r + dz]
            }
            mesh.polygon(corners, grains[random.next() > 0.5 ? 0 : 1])
        }
        return mesh
    }

    // MARK: Sea

    /// The sea's corners. Each one knows how far it is from the shore and from
    /// the horizon, so the colors come from a small ramp texture.
    struct Sea {
        var positions: [Vec3] = []
        var ramp: [SIMD2<Float>] = []
        var waves: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        /// Only the triangles near a shore, for the foam.
        var foam: [UInt32] = []

        /// Distances the ramp covers.
        static let nearest: Float = -1, farthest: Float = 7
    }

    static func sea(islet: Bool, extra: Float) -> Sea {
        var lines: [Float] = []
        var x: Float = -110
        while x <= 110 {
            lines.append(x)
            let a = abs(x + 0.001)
            x += a > 60 ? 12.5 : a > 30 ? 6 : a > 17 ? 2.5 : a > 14 ? 1 : 0.25
        }
        var sea = Sea()
        let n = lines.count
        for z in lines {
            for x in lines {
                let wobble: Float = 0.13 * sin(x * 1.9) + 0.11 * sin(z * 2.3)
                let d = shore(x, z, islet: islet, extra: extra) + wobble * 0.6
                sea.positions.append([x, 0, z])
                sea.ramp.append([clamp((d - Sea.nearest) / (Sea.farthest - Sea.nearest), 0.002, 0.998), clamp(1 - smooth(16, 70, hypot2(x, z)), 0.02, 0.98)])
                sea.waves.append([x / 9, z / 9])
            }
        }
        let from = (Float(0.0) - Sea.nearest) / (Sea.farthest - Sea.nearest), to = (Float(1.7) - Sea.nearest) / (Sea.farthest - Sea.nearest)
        for i in 0..<(n - 1) {
            for j in 0..<(n - 1) {
                let a = UInt32(i * n + j), b = a + 1, c = a + UInt32(n), d = c + 1
                let quad = [a, c, b, b, c, d]
                sea.indices += quad
                let us = [a, b, c, d].map { sea.ramp[Int($0)].x }
                if us.max()! > from, us.min()! < to { sea.foam += quad }
            }
        }
        return sea
    }

    // MARK: Things that were always there

    /// Rocks, driftwood, shells, grass tufts, the path and the letterbox.
    static func scenery(_ style: IslandStyle, excluding places: [IslandKeepsakes.Place] = []) -> IslandMesh {
        var mesh = IslandMesh(), random = IslandRandom(9)
        let rock = IslandPaint("#a9a39b")
        for (x, z, s) in [(-4.5, 2.2, 0.3), (-4.25, 2.55, 0.19), (4.75, 1.9, 0.27), (4.5, 2.25, 0.16), (-5, -1.3, 0.22), (2.5, 4.35, 0.17)] as [(Float, Float, Float)] {
            mesh.add(.sphere(s, rock, segments: 9), at: [x, 0.24, z], turned: euler(random.next(), random.next() * 3, random.next()), scale: [1, 0.75, 0.9])
        }
        mesh.add(.cylinder(0.08, 0.12, 1.1, IslandPaint("#c7a982"), segments: 10), at: [-1.95, 0.22, 4.6], turned: euler(1.55, 0, 1.2))
        let blades = [IslandPaint("#7fae59"), IslandPaint("#8fbd67")]
        for _ in 0..<95 {
            let a = random.next(0...(2 * .pi)), r = random.next().squareRoot() * 4.05, x = cos(a) * r, z = sin(a) * r, paint = random.pick(blades)
            if hypot2(x - 1.75, z - 0.55) < 0.85 || (abs(x + 1.55) < 1.7 && abs(z + 1.35) < 1.5) { continue }
            let covered = places.contains { $0.contains([x, z], margin: 0.12) }
            for k in -1...1 {
                // Draw the same random heights even when this tuft is hidden.
                let height = random.next(0.75...1.25)
                if covered { continue }
                mesh.add(.cylinder(0.0001, 0.026, 0.18, paint, segments: 5, open: true), at: [x + Float(k) * 0.045, grass + 0.07, z], turned: euler(0, Float(k), Float(-k) * 0.38), scale: [1, height, 1])
            }
        }
        for i in 0..<12 {
            let a = random.next(0.4...2.9), r = random.next(4.9...5.15), x = cos(a) * r, z = sin(a) * r
            mesh.add(.sphere(1, IslandPaint(["#f7c9bd", "#fff3e6", "#e9b9a4"][i % 3], snow: 0), segments: 8), at: [x, height(x, z) + 0.01, z], turned: euler(random.next(-0.3...0.3), random.next() * 6, 0), scale: [0.07, 0.035, 0.06])
        }
        let stone = IslandPaint("#e6d9c6")
        for (i, p) in path.enumerated() {
            mesh.add(.sphere(1, stone, segments: 14), at: [p.x + 0.16, grass + 0.01, p.y], turned: euler(0, Float(i), 0), scale: [0.23, 0.035, 0.19])
            if i % 2 == 1 { mesh.add(.sphere(1, stone, segments: 12), at: [p.x - 0.2, grass + 0.01, p.y + 0.1], turned: euler(0, Float(i) * 2, 0), scale: [0.13, 0.03, 0.12]) }
        }
        var letterbox = IslandMesh()
        letterbox.add(.cylinder(0.035, 0.045, 0.6, IslandPaint(style.wood[2]), segments: 10), at: [0, 0.3, 0])
        letterbox.add(.box(0.3, 0.22, 0.4, IslandPaint(style.door), round: 0.06), at: [0, 0.68, 0])
        letterbox.add(.box(0.02, 0.16, 0.06, IslandPaint("#e07a45"), round: 0.008), at: [0.17, 0.82, 0.06])
        mesh.add(letterbox, at: [-2.35, grass, 0.55], turned: euler(0, 0.5, 0))
        return mesh
    }

    static let path: [SIMD2<Float>] = [[-1.45, 0.1], [-1.2, 0.62], [-0.85, 1.1], [-0.4, 1.5], [0.05, 1.95], [0.3, 2.5], [0.42, 3.05], [0.5, 3.55]]
}
