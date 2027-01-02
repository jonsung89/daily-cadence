import simd

/// Trees, bushes and flowers.
nonisolated enum IslandTrees {
    /// Round clumps of leaves: x, y, z and size.
    typealias Clump = SIMD4<Float>

    static let full: [Clump] = [
        [0, 0.55, 0, 0.8], [-0.72, 0.2, 0.12, 0.58], [0.72, 0.24, 0.1, 0.6], [0.08, 0.18, 0.62, 0.58],
        [-0.1, 0.2, -0.6, 0.58], [-0.38, 0.95, 0.2, 0.55], [0.42, 1, -0.05, 0.56], [0.02, 1.34, 0.05, 0.48],
    ]
    static let round: [Clump] = [[0, 0.5, 0, 0.72], [-0.5, 0.25, 0.2, 0.5], [0.52, 0.28, 0.15, 0.5], [0.05, 0.95, 0, 0.52]]

    /// One goal's tree at a point in its life.
    struct Tree: Hashable {
        /// 0 for bare soil to 1 for fully grown.
        var grown: Float
        var leaves: String
        var fruit: String
        var isBig: Bool
        var seed: Int

        /// How tall a tree is after so many tasks. The first few show the most.
        static func grown(after tasks: Int) -> Float { tasks <= 0 ? 0.05 : min(1, 0.08 + 0.92 * (Float(tasks) / 50).squareRoot()) }
        var isSprout: Bool { grown < 0.17 }
        /// Its size on the island.
        var scale: Float { isSprout ? 0.7 + grown * 5 : (0.3 + 0.72 * smooth(0.1, 0.9, grown)) * (isBig ? 1.04 : 0.95) }
        /// Roughly where its top is.
        var top: Float { isSprout ? 0.4 : scale * (isBig ? 3.5 : 2.9) }
    }

    /// The trunk, which stands still, and the crown, which moves in the wind
    /// around `crownAt`.
    static func meshes(_ tree: Tree) -> (trunk: IslandMesh, crown: IslandMesh, crownAt: Vec3) {
        guard !tree.isSprout else { return (sprout(), IslandMesh(), .zero) }
        let clumps = tree.isBig ? full : round, h: Float = tree.isBig ? 1.65 : 1.5, bend: Float = tree.seed % 2 == 0 ? 0.1 : -0.1
        let big = smooth(0.1, 0.9, tree.grown), thick = 0.6 + 0.4 * big
        var crown = IslandMesh(), shown: [Clump] = []
        var random = IslandRandom(tree.seed)
        for (i, clump) in clumps.enumerated() {
            let from: Float = tree.isBig ? 0.2 + Float(i) * 0.065 : 0.2 + Float(i) * 0.12
            let size = i == 0 ? 0.6 + 0.4 * smooth(0.12, 0.45, tree.grown) : smooth(from, from + 0.14, tree.grown)
            guard size > 0.02 else { continue }
            let q = clump.w * size
            shown.append([clump.x, clump.y, clump.z, q])
            crown.add(self.clump(q, leaves: Int(280 * clump.w * clump.w / 0.5 * (0.5 + 0.5 * size)), tree.leaves, .leaves, &random), at: [clump.x, clump.y, clump.z])
        }
        // Blossom first, then fruit.
        let blossom = smooth(0.66, 0.72, tree.grown) * (1 - smooth(0.86, 0.94, tree.grown))
        if blossom > 0.02 {
            for (p, n) in spots(shown, count: 48, apart: 0.2, seed: tree.seed + 91) { crown.add(bloom("#fbd3cf", size: 1.5 * blossom), at: p, turned: simd_quatf(from: [0, 1, 0], to: n)) }
        }
        let ripe = smooth(0.84, 0.97, tree.grown)
        if ripe > 0.02 {
            let all = spots(shown, count: tree.isBig ? 10 : 7, apart: 0.3, seed: tree.seed + 37)
            for (p, n) in all.prefix(max(1, Int((Float(all.count) * ripe).rounded()))) {
                crown.add(.sphere(0.12, IslandPaint(tree.fruit, snow: 0.4), scale: [1, 0.9, 1], segments: 14), at: p + n * 0.04 - [0, 0.05, 0])
                crown.add(.leaf(width: 0.12, length: 0.2, IslandPaint("#5f9148")), at: p + n * 0.04 + [0.05, 0.075, 0], turned: euler(0.3, 1.2, 0.3))
            }
        }
        return (trunk(h, 0.22 * thick, bend), crown, [bend * 0.7, h, 0])
    }

    static func sprout() -> IslandMesh {
        var mesh = IslandMesh()
        let green = IslandPaint("#8cc861")
        mesh.add(.cylinder(0.025, 0.035, 0.3, green, segments: 8), at: [0, 0.15, 0])
        let leaf = IslandMesh.sphere(1, green, scale: [0.2, 0.035, 0.11], segments: 12).moved([0.18, 0, 0])
        mesh.add(leaf, at: [0, 0.3, 0], turned: euler(0, 0.3, 0.5))
        mesh.add(leaf, at: [0, 0.3, 0], turned: euler(0, 3.5, 0.45))
        return mesh
    }

    /// The bed a goal's tree grows in, ringed with stones.
    static func bed(_ size: Float) -> IslandMesh {
        var mesh = IslandMesh(), random = IslandRandom(5)
        mesh.add(.sphere(1, IslandPaint("#7d5a40", snow: 0.4), scale: [0.62, 0.1, 0.62], segments: 24))
        for i in 0..<13 {
            let a = Float(i) / 13 * 2 * .pi
            mesh.add(.sphere(1, IslandPaint("#d5cabb"), segments: 9), at: [cos(a) * 0.66, 0.03, sin(a) * 0.66], turned: euler(0, a, 0), scale: [random.next(0.09...0.13), 0.075, random.next(0.08...0.11)])
        }
        return mesh.moved(.zero, scale: [size, 1, size])
    }

    static func bush(_ seed: Int) -> IslandMesh {
        var mesh = IslandMesh(), random = IslandRandom(seed)
        for (x, y, z, r) in [(0, 0.28, 0, 0.42), (0.36, 0.2, 0.08, 0.3), (-0.36, 0.2, 0.05, 0.3)] as [(Float, Float, Float, Float)] {
            mesh.add(clump(r, leaves: 110, "#6f9f58", .bush, &random), at: [x, y, z])
        }
        return mesh
    }

    /// The small flowers in a full garden are drawn in the same mesh.
    static func flower(_ f: IslandGarden.Flower, _ hex: String) -> IslandMesh {
        guard f.isBud else { return flower(hex, height: f.tall, turn: f.turn, size: f.size) }
        var mesh = IslandMesh()
        let green = IslandPaint("#6d9e54"), petal = IslandPaint(hex, snow: 0.35)
        let center = Vec3(0, f.tall, 0), r = f.size
        for i in 0..<5 {
            let angle = f.turn + Float(i) * 1.2566
            let outward = Vec3(cos(angle), 0, sin(angle)), side = Vec3(-outward.z, 0, outward.x)
            let middle = center + outward * (r * 0.66), edge = side * (r * 0.41)
            mesh.polygon([center, middle + edge, center + outward * r + [0, r * 0.18, 0], middle - edge], petal)
            if i < 3 {
                let a = Float(i) * 2.0944, b = a + 2.0944
                let left = Vec3(cos(a), 0, sin(a)) * (r * 0.14), right = Vec3(cos(b), 0, sin(b)) * (r * 0.14)
                mesh.polygon([left, center + left, center + right, right], green)
            }
        }
        let d = r * 0.33, top = center + Vec3(0, 0.003, 0)
        mesh.polygon([top + [-d, 0, 0], top + [0, 0, d], top + [d, 0, 0], top + [0, 0, -d]], IslandPaint("#f3c65f"))
        return mesh
    }

    static func flower(_ hex: String, height h: Float, turn: Float, size: Float) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.add(.cylinder(0.013, 0.018, h, IslandPaint("#6d9e54"), segments: 5, open: true), at: [0, h / 2, 0])
        mesh.add(bloom(hex, size: size), at: [0, h, 0], turned: euler(0.5, 0, 0) * euler(0, turn, 0))
        return mesh
    }

    static func bloom(_ hex: String, size: Float) -> IslandMesh {
        var mesh = IslandMesh()
        let petal = IslandMesh.sphere(1, IslandPaint(hex, snow: 0.35), scale: [0.05, 0.016, 0.035], segments: 8).moved([0.045, 0, 0])
        for k in 0..<5 { mesh.add(petal, turned: euler(0, Float(k) * 1.2566, 0), scale: Vec3(repeating: size)) }
        mesh.add(.sphere(0.019 * size, IslandPaint("#f3c65f", snow: 0.3), segments: 8), at: [0, 0.012 * size, 0])
        return mesh
    }

    // MARK: Parts

    private static func clump(_ r: Float, leaves n: Int, _ hex: String, _ season: IslandPaint.Season, _ random: inout IslandRandom) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.add(.sphere(r * 0.93, IslandPaint(hex, season: season, shade: 0.62), segments: 14))
        for i in 0..<n {
            let y = 1 - 2 * (Float(i) + 0.5) / Float(n), a = Float(i) * 2.39996 + random.next(-0.12...0.12), q = (1 - y * y).squareRoot()
            let d = Vec3(cos(a) * q, y, sin(a) * q)
            var down = Vec3(0, -1, 0) + d * d.y
            if simd_length_squared(down) < 0.02 { down = [1, 0, 0] }
            down = simd_normalize(down)
            let up = simd_normalize(d * 0.86 - down * 0.5), z = simd_normalize(down - up * simd_dot(down, up)), x = simd_cross(up, z)
            // Lighter on top. In steps, so each tree only needs a few paints.
            let shade = clamp(0.72 + 0.3 * y + random.next(-0.09...0.12), 0.44, 1.12)
            let paint = IslandPaint(hex, season: season, shade: (shade * 12).rounded() / 12), s = random.next(0.95...1.35)
            mesh.add(.leaf(width: 0.21, length: 0.3, paint), at: d * r * random.next(0.95...1.03), turned: simd_quatf(simd_float3x3(x, up, z)), scale: Vec3(repeating: s))
        }
        return mesh
    }

    private static func trunk(_ h: Float, _ r: Float, _ bend: Float) -> IslandMesh {
        var mesh = IslandMesh()
        func at(_ t: Float, _ a: Float) -> Vec3 {
            let w = r * (1 - 0.5 * t + 0.95 * pow(1 - t, 7))
            return [cos(a) * w * (1 + 0.07 * sin(a * 5) * (1 - t)) + bend * sin(t * 2.4), t * h, sin(a) * w]
        }
        mesh.grid(rows: 12, columns: 14, IslandPaint("#8a6448")) { i, j in
            let t = 1 - Float(i) / 12, a = -Float(j) / 14 * 2 * .pi, p = at(t, a)
            return (p, simd_cross(at(max(0, t - 0.02), a) - at(min(1, t + 0.02), a), at(t, a - 0.05) - at(t, a + 0.05)))
        }
        return mesh
    }

    /// Places on the outside of the crown, spread out.
    private static func spots(_ clumps: [Clump], count: Int, apart: Float, seed: Int) -> [(Vec3, Vec3)] {
        var random = IslandRandom(seed), found: [(Vec3, Vec3)] = []
        for _ in 0..<900 where found.count < count {
            let c = random.pick(clumps), d = simd_normalize(Vec3(random.next(-1...1), random.next(-0.45...0.9), random.next(-0.3...1)))
            let p = Vec3(c.x, c.y, c.z) + d * c.w * 1.05
            let isOutside = clumps.allSatisfy { simd_distance(p, Vec3($0.x, $0.y, $0.z)) > $0.w * 0.99 }
            if isOutside, found.allSatisfy({ simd_distance($0.0, p) > apart }) { found.append((p, d)) }
        }
        return found
    }
}
