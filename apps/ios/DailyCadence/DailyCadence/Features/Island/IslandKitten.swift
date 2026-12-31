import simd

/// The two kittens every island has, and how they're made.
nonisolated enum IslandKitten: Int, CaseIterable {
    /// Short black fur and yellow-green eyes.
    case black
    /// A long-haired brown tabby with a dark, bushy tail.
    case tabby

    var size: Float { self == .black ? 1.12 : 1 }

    /// Meshes for each joint, each made around that joint. They face +z.
    struct Parts: Sendable {
        var torso = IslandMesh(), head = IslandMesh()
        var open = IslandMesh(), closed = IslandMesh()
        /// Front left, front right, back left, back right.
        var legs: [IslandMesh] = []
        /// From the root to the tip.
        var tail: [IslandMesh] = []
    }

    // Where the joints are, from the hips.
    static let hips: Float = 0.135, leg: Float = 0.135
    static let headAt = Vec3(0, 0.115, 0.24)
    static let legsAt: [Vec3] = [[-0.05, 0, 0.185], [0.05, 0, 0.185], [-0.055, 0, -0.005], [0.055, 0, -0.005]]
    static let tailAt = Vec3(0, 0.045, -0.085)
    static let tailStep: Float = 0.034, tailJoints = 9

    private static func soft(_ hex: String) -> IslandPaint { IslandPaint(hex, snow: 0) }

    var parts: Parts { self == .black ? Self.sleek : Self.fluffy }

    private static var sleek: Parts {
        let fur = soft("#24211f")
        var parts = Parts()
        parts.torso = torso(wide: 1, ruff: 0) { _ in fur }
        parts.head = head(cheeks: 0.8) { _ in fur }
        ears(&parts.head, fur, inside: soft("#5d3f38"), size: 1)
        nose(&parts.head, soft("#4b4140"), mouth: soft("#0f0d0c"))
        eyes(&parts, iris: soft("#c3cf55"), rim: soft("#0f0d0c"), lid: soft("#8a8079"))
        parts.legs = (0..<4).map { limb(0.024, isBack: $0 > 1) { _ in fur } }
        parts.tail = tail([0.022, 0.021, 0.02, 0.0195, 0.019, 0.0185, 0.018, 0.017, 0.015, 0.012]) { _ in fur }
        return parts
    }

    private static var fluffy: Parts {
        let fur = tone("#87745f"), dark = tone("#45382e"), tan = tone("#b39470"), cream = tone("#ecdfcb")
        var parts = Parts()
        // The markings are in the fur itself, with soft edges, so its shape
        // stays smooth.
        parts.torso = torso(wide: 1.1, ruff: 1) { (at: Vec3) -> IslandPaint in
            let up: Float = at.y - 0.03, side: Float = abs(at.x)
            let low: Float = up - max(0, at.z - 0.15) * 0.75, chest: Float = smooth(0.02, -0.045, low)
            let bib: Float = smooth(0.06, 0.02, side) * smooth(0.2, 0.25, at.z)
            // Slanted, broken stripes that fade out down the sides.
            let slant: Float = (at.z + side * 0.35) * 112, wobble: Float = sin(side * 70) * 0.5, wave: Float = sin(slant + wobble)
            let bars: Float = smooth(0.35, 0.85, wave) * smooth(-0.03, 0.035, up) * smooth(0.2, 0.16, at.z)
            let spine: Float = smooth(0.02, 0.009, side) * smooth(0.05, 0.075, up) * smooth(0.21, 0.17, at.z)
            var color = simd_mix(fur, tan, Vec3(repeating: chest))
            color = simd_mix(color, cream, Vec3(repeating: bib * 0.7))
            return painted(simd_mix(color, dark, Vec3(repeating: max(bars * 0.7, spine * 0.9))))
        }
        parts.head = head(cheeks: 1.1) { (at: Vec3) -> IslandPaint in
            let side: Float = abs(at.x), front: Float = smooth(0.01, 0.05, at.z)
            // Darker on top, pale around the eyes, and cream at the mouth and chin.
            let crown: Float = smooth(0.05, 0.1, at.y) * 0.45
            let eye: Float = hypot2(side - eyeAt.x, (at.y - eyeAt.y) * 0.95), pale: Float = smooth(0.046, 0.036, eye) * front
            let bridge: Float = smooth(0.017, 0.008, side) * smooth(0.05, 0.02, at.y) * front
            let mouth: Float = smooth(0.056, 0.042, hypot2(side, (at.y + 0.052) * 1.35)) * front
            // The M on its forehead, and a line back from each eye.
            let m: Float = smooth(0.25, 0.75, cos((side - 0.013) * 270)) * smooth(0.04, 0.054, at.y) * smooth(-0.07, -0.02, at.z) * smooth(0.075, 0.066, side)
            let first: Float = smooth(0.0085, 0.004, abs(at.y - 0.004 + (side - 0.08) * 0.35))
            let second: Float = smooth(0.0075, 0.0035, abs(at.y + 0.026 + (side - 0.08) * 0.3))
            let lines: Float = max(first, second) * smooth(0.076, 0.084, side) * smooth(-0.045, -0.015, at.z)
            var color = simd_mix(fur, dark, Vec3(repeating: crown))
            color = simd_mix(color, tan, Vec3(repeating: bridge))
            color = simd_mix(color, cream, Vec3(repeating: max(mouth, pale * 0.7)))
            return painted(simd_mix(color, dark, Vec3(repeating: max(m, lines) * 0.92)))
        }
        ears(&parts.head, painted(simd_mix(fur, dark, Vec3(repeating: 0.35))), inside: soft("#d8b3a2"), size: 1.14)
        nose(&parts.head, soft("#bd6b58"), mouth: soft("#5b463a"))
        eyes(&parts, iris: soft("#b5a552"), rim: soft("#2b221c"), lid: soft("#2b221c"))
        parts.legs = (0..<4).map { limb(0.029, isBack: $0 > 1) { (at: Vec3) -> IslandPaint in
            let bars: Float = smooth(0.3, 0.9, sin(at.y * 240 + at.x * 30)) * smooth(-0.11, -0.095, at.y) * smooth(-0.01, -0.03, at.y)
            let color = simd_mix(fur, tan, Vec3(repeating: smooth(-0.07, -0.11, at.y)))
            return painted(simd_mix(color, dark, Vec3(repeating: bars * 0.5)))
        } }
        // Thin where it starts, bushy in the middle and darker to the tip.
        let tip = tone("#352a23")
        parts.tail = tail([0.024, 0.032, 0.039, 0.044, 0.047, 0.047, 0.045, 0.039, 0.03, 0.018]) { painted(simd_mix(fur, tip, Vec3(repeating: smooth(0.05, 0.75, $0)))) }
        return parts
    }

    /// One smooth body: chest, belly and hips run into each other.
    private static func torso(wide: Float, ruff: Float, paint: (Vec3) -> IslandPaint) -> IslandMesh {
        skin(from: [0, 0.03, 0.09], stretch: [1, 1, 1.7], rows: 52, columns: 48, paint: paint) { at in
            var d = egg(at - Vec3(0, 0.03, 0.08), Vec3(0.078 * wide, 0.08 * wide, 0.14))
            d = blend(d, egg(at - Vec3(0, 0.052, 0.185), Vec3(0.07 * wide, 0.082 * wide, 0.075)), 0.05)
            // Long fur on the chest, in soft locks.
            if ruff > 0 {
                let around = atan2(at.x, 0.05 - at.y), locks: Float = 0.006 * sin(around * 9) * smooth(0.13, 0.2, at.z)
                d = blend(d, egg(at - Vec3(0, 0.03, 0.2), Vec3(0.086, 0.094, 0.078)) + locks, 0.03)
            }
            for s in [-1, 1] as [Float] { d = blend(d, egg(at - Vec3(s * 0.036, 0.012, -0.005), Vec3(0.05 * wide, 0.07 * wide, 0.075)), 0.04) }
            return d
        }
    }

    /// A leg that narrows to a small paw.
    private static func limb(_ r: Float, isBack: Bool, paint: (Vec3) -> IslandPaint) -> IslandMesh {
        skin(from: [0, -0.06, 0], stretch: [1, 3, 1], rows: 30, columns: 18, paint: paint) { at in
            let top = r * (isBack ? 1.45 : 1.2), down = clamp(-at.y / (leg - r))
            let wide: Float = top + (r * 0.86 - top) * smooth(0, 0.7, down)
            let shaft: Float = simd_length(at - Vec3(0, -down * (leg - r), 0)) - wide
            let paw = egg(at - Vec3(0, -leg + r * 0.7, r * 0.35), Vec3(r * 1.02, r * 0.72, r * 1.25))
            return max(blend(shaft, paw, 0.018), -leg - at.y)
        }
    }

    /// Short lengths that each end as wide as the next one starts, with a
    /// ball in every joint, so it bends without gaps or beads.
    private static func tail(_ wide: [Float], paint: (Float) -> IslandPaint) -> [IslandMesh] {
        (0..<tailJoints).map { i in
            let a = wide[i], b = wide[i + 1]
            var mesh = IslandMesh.sphere(a * 0.985, paint(Float(i) / Float(tailJoints)), segments: 16)
            for half in 0..<2 {
                let from = Float(half) / 2, r0 = a + (b - a) * from, r1 = a + (b - a) * (from + 0.5)
                mesh.add(.cylinder(r0, r1, tailStep / 2, paint((Float(i) + from) / Float(tailJoints)), segments: 16, open: true), at: [0, 0, -tailStep * (from + 0.25)], turned: euler(.pi / 2, 0, 0))
            }
            if i == tailJoints - 1 { mesh.add(.sphere(b, paint(1), scale: [1, 1, 1.5], segments: 16), at: [0, 0, -tailStep]) }
            return mesh
        }
    }

    // MARK: Smooth shapes

    /// The surface where `distance` is zero, found by looking out from a point
    /// inside. Each small patch has one paint.
    private static func skin(from middle: Vec3, stretch: Vec3, rows: Int, columns: Int, paint: (Vec3) -> IslandPaint, distance: (Vec3) -> Float) -> IslandMesh {
        func corner(_ i: Int, _ j: Int) -> (Vec3, Vec3) {
            let down = Float(i) / Float(rows) * .pi, around = -Float(j % columns) / Float(columns) * 2 * .pi
            let way = simd_normalize(Vec3(cos(around) * sin(down), cos(down), sin(around) * sin(down)) * stretch)
            var near: Float = 0, far: Float = 0.4
            for _ in 0..<16 {
                let half = (near + far) / 2
                if distance(middle + way * half) < 0 { near = half } else { far = half }
            }
            let at = middle + way * near, e: Float = 0.002
            func slope(_ step: Vec3) -> Float { distance(at + step) - distance(at - step) }
            return (at, simd_normalize(Vec3(slope([e, 0, 0]), slope([0, e, 0]), slope([0, 0, e]))))
        }
        let corners = (0...rows).map { i in (0...columns).map { corner(i, $0) } }
        var mesh = IslandMesh()
        for i in 0..<rows {
            for j in 0..<columns {
                let a = corners[i][j], b = corners[i][j + 1], c = corners[i + 1][j], d = corners[i + 1][j + 1]
                /// A spot in this patch, from 0 to 1 down and across.
                func spot(_ v: Float, _ u: Float) -> (Vec3, Vec3) {
                    let across = Vec3(repeating: u), down = Vec3(repeating: v)
                    let place = simd_mix(simd_mix(a.0, b.0, across), simd_mix(c.0, d.0, across), down)
                    return (place, simd_mix(simd_mix(a.1, b.1, across), simd_mix(c.1, d.1, across), down))
                }
                let middle = paint(spot(0.5, 0.5).0)
                // Patches with the edge of a marking in them are cut finer.
                let cuts = [a, b, c, d].allSatisfy { simd_length(tone(paint($0.0).hex) - tone(middle.hex)) < 24 } ? 1 : 3, step = 1 / Float(cuts)
                for v in 0..<cuts {
                    for u in 0..<cuts {
                        let color = cuts == 1 ? middle : paint(spot((Float(v) + 0.5) * step, (Float(u) + 0.5) * step).0)
                        mesh.grid(rows: 1, columns: 1, color) { spot(Float(v + $0) * step, Float(u + $1) * step) }
                    }
                }
            }
        }
        return mesh
    }

    /// Roughly how far a point is from an egg around the origin.
    private static func egg(_ at: Vec3, _ size: Vec3) -> Float {
        let a = simd_length(at / size), b = simd_length(at / (size * size))
        return b < 1e-5 ? -size.min() : a * (a - 1) / b
    }

    /// Joins two shapes with a soft curve between them.
    private static func blend(_ a: Float, _ b: Float, _ soft: Float) -> Float {
        let h = max(0, soft - abs(a - b)) / soft
        return min(a, b) - h * h * soft / 4
    }

    private static func tone(_ hex: String) -> Vec3 {
        let n = Int(hex.dropFirst(), radix: 16) ?? 0
        return [Float(n >> 16 & 255), Float(n >> 8 & 255), Float(n & 255)]
    }

    /// Rounded a little, so soft edges don't need too many paints.
    private static func painted(_ tone: Vec3) -> IslandPaint {
        let hex = [tone.x, tone.y, tone.z].map { (part: Float) -> String in
            let text = String(min(255, Int((part / 7).rounded()) * 7), radix: 16)
            return text.count < 2 ? "0" + text : text
        }
        return soft("#" + hex.joined())
    }

    // MARK: Faces

    private static let eyeAt = Vec3(0.047, 0.006, 0.086)

    /// Round, with full cheeks and a soft muzzle that are part of it.
    private static func head(cheeks: Float, paint: (Vec3) -> IslandPaint) -> IslandMesh {
        skin(from: .zero, stretch: .one, rows: 44, columns: 56, paint: paint) { at in
            var d = egg(at, Vec3(0.115, 0.1, 0.1))
            for s in [-1, 1] as [Float] { d = blend(d, egg(at - Vec3(s * 0.05 * cheeks, -0.034, 0.012), Vec3(0.06, 0.05, 0.07)), 0.045) }
            for s in [-1, 1] as [Float] { d = blend(d, egg(at - Vec3(s * 0.017, -0.043, 0.082), Vec3(0.027, 0.021, 0.028)), 0.014) }
            return blend(d, egg(at - Vec3(0, -0.062, 0.07), Vec3(0.022, 0.018, 0.026)), 0.014)
        }
    }

    /// Wide at the bottom, with rounded tips.
    private static func ears(_ head: inout IslandMesh, _ fur: IslandPaint, inside: IslandPaint, size: Float) {
        func ear(_ paint: IslandPaint) -> IslandMesh {
            .lathe(IslandMesh.curve([[0.052, 0], [0.043, 0.036], [0.028, 0.07], [0.012, 0.094], [0.0002, 0.1]], count: 16), paint, segments: 22)
        }
        for s in [-1, 1] as [Float] {
            let turned = euler(-0.05, s * 0.22, 0) * euler(0, 0, s * -0.36), at = Vec3(s * 0.062, 0.052, -0.005)
            head.add(ear(fur), at: at, turned: turned, scale: Vec3(1, 1, 0.42) * size)
            head.add(ear(inside), at: at + turned.act([0, 0.012, 0.0135] * size), turned: turned, scale: Vec3(0.7, 0.76, 0.26) * size)
        }
    }

    private static func nose(_ head: inout IslandMesh, _ color: IslandPaint, mouth: IslandPaint) {
        head.add(.sphere(0.0118, color, scale: [1.2, 0.78, 0.7], segments: 14), at: [0, -0.026, 0.108])
        for s in [-1, 1] as [Float] {
            head.add(.torus(0.0088, 0.0017, mouth, arc: .pi, segments: 12, sides: 6), at: [s * 0.0088, -0.0445, 0.1085], turned: euler(0.1, s * 0.12, 0) * euler(0, 0, .pi))
        }
    }

    /// Big and round, with wide pupils that both look the same way: ahead.
    private static func eyes(_ parts: inout Parts, iris: IslandPaint, rim: IslandPaint, lid: IslandPaint) {
        let black = soft("#0d0b0a"), white = soft("#ffffff")
        for s in [-1, 1] as [Float] {
            let turned = euler(-0.04, s * 0.32, 0), at = Vec3(s * eyeAt.x, eyeAt.y, eyeAt.z)
            func put(_ r: Float, _ paint: IslandPaint, _ x: Float, _ y: Float, _ z: Float, flat: Float) {
                parts.open.add(.sphere(r, paint, scale: [1, 1, flat], segments: 22), at: at + turned.act([x, y, z]), turned: turned)
            }
            put(0.0325, rim, 0, 0, 0, flat: 0.3)
            put(0.0295, iris, 0, 0, 0.0022, flat: 0.34)
            put(0.0238, black, s * -0.0016, 0, 0.0052, flat: 0.38)
            // The light comes from one side, so it's in the same place in both.
            put(0.0072, white, s * -0.0016 - 0.0075, 0.0088, 0.0118, flat: 0.4)
            put(0.0034, white, s * -0.0016 + 0.0075, -0.0075, 0.0122, flat: 0.4)
            parts.closed.add(.torus(0.022, 0.0036, lid, arc: .pi, segments: 14, sides: 6), at: at + turned.act([0, 0.008, 0.008]), turned: turned * euler(0, 0, .pi))
        }
    }
}
