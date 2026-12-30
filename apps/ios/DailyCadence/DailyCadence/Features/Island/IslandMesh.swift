import RealityKit
import simd

/// Triangles for the island, with a paint on every corner. Shapes are added
/// one after another and drawn together.
nonisolated struct IslandMesh {
    private(set) var positions: [Vec3] = []
    private(set) var normals: [Vec3] = []
    private(set) var paints: [IslandPaint] = []
    /// For each corner, which of `paints`.
    private(set) var painted: [Int32] = []
    private(set) var indices: [UInt32] = []

    var isEmpty: Bool { indices.isEmpty }
    var triangles: Int { indices.count / 3 }

    init() {}

    // MARK: Building blocks

    private mutating func index(of paint: IslandPaint) -> Int32 {
        if let last = paints.last, last == paint { return Int32(paints.count - 1) }
        if let known = paints.firstIndex(of: paint) { return Int32(known) }
        paints.append(paint)
        return Int32(paints.count - 1)
    }

    /// Adds a grid of corners joined into quads. `corner` gives a position and
    /// normal for a row and column.
    mutating func grid(rows: Int, columns: Int, _ paint: IslandPaint, corner: (Int, Int) -> (Vec3, Vec3)) {
        let start = UInt32(positions.count), p = index(of: paint)
        for i in 0...rows {
            for j in 0...columns {
                let (position, normal) = corner(i, j)
                positions.append(position)
                normals.append(simd_length_squared(normal) > 1e-9 ? simd_normalize(normal) : [0, 1, 0])
                painted.append(p)
            }
        }
        let w = UInt32(columns + 1)
        for i in 0..<UInt32(rows) {
            for j in 0..<UInt32(columns) {
                let a = start + i * w + j, b = a + 1, c = a + w, d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
    }

    /// A flat polygon with its corners in counterclockwise order seen from
    /// the side its normal points to.
    mutating func polygon(_ corners: [Vec3], _ paint: IslandPaint) {
        guard corners.count > 2 else { return }
        let normal = simd_normalize(simd_cross(corners[1] - corners[0], corners[2] - corners[0]))
        let start = UInt32(positions.count), p = index(of: paint)
        for corner in corners {
            positions.append(corner)
            normals.append(normal)
            painted.append(p)
        }
        for i in 1..<UInt32(corners.count - 1) { indices += [start, start + i, start + i + 1] }
    }

    /// Adds another mesh, moved, turned and scaled.
    mutating func add(_ other: IslandMesh, at position: Vec3 = .zero, turned: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), scale: Vec3 = .one) {
        let start = UInt32(positions.count), map = other.paints.map { index(of: $0) }
        positions += other.positions.map { position + turned.act($0 * scale) }
        normals += other.normals.map { simd_normalize(turned.act($0 / scale)) }
        painted += other.painted.map { map[Int($0)] }
        indices += other.indices.map { $0 + start }
    }

    func moved(_ position: Vec3, turned: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), scale: Vec3 = .one) -> IslandMesh {
        var result = IslandMesh()
        result.add(self, at: position, turned: turned, scale: scale)
        return result
    }

    /// Changes corners in place, for bending a shape. Normals are kept.
    mutating func bend(_ change: (Vec3) -> Vec3) { positions = positions.map(change) }

    var bounds: (min: Vec3, max: Vec3) {
        positions.reduce((Vec3(repeating: .infinity), Vec3(repeating: -.infinity))) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }

    // MARK: Shapes, centered on the origin unless noted

    static func sphere(_ radius: Float, _ paint: IslandPaint, scale: Vec3 = .one, segments: Int = 16) -> IslandMesh {
        // Full turns and the whole way from top to bottom.
        dome(radius, paint, scale: scale, segments: segments, from: 0, to: .pi)
    }

    /// Part of a sphere, from one angle down from the top to another.
    static func dome(_ radius: Float, _ paint: IslandPaint, scale: Vec3 = .one, segments: Int = 20, from: Float = 0, to: Float) -> IslandMesh {
        var mesh = IslandMesh()
        let rows = max(3, Int((Float(segments) * 0.6 * (to - from) / .pi).rounded(.up)))
        mesh.grid(rows: rows, columns: segments, paint) { i, j in
            let down = from + (to - from) * Float(i) / Float(rows), around = -Float(j) / Float(segments) * 2 * .pi
            let n = Vec3(cos(around) * sin(down), cos(down), sin(around) * sin(down))
            return (n * radius * scale, n / scale)
        }
        return mesh
    }

    /// `top` and `bottom` are radii. `open` leaves out the ends.
    static func cylinder(_ top: Float, _ bottom: Float, _ height: Float, _ paint: IslandPaint, segments: Int = 14, open: Bool = false) -> IslandMesh {
        var mesh = IslandMesh()
        let slope = (bottom - top) / height
        mesh.grid(rows: 1, columns: segments, paint) { i, j in
            let a = -Float(j) / Float(segments) * 2 * .pi, r = i == 0 ? top : bottom
            return ([cos(a) * r, i == 0 ? height / 2 : -height / 2, sin(a) * r], [cos(a), slope, sin(a)])
        }
        guard !open else { return mesh }
        for (radius, y) in [(top, height / 2), (bottom, -height / 2)] where radius > 0.0001 {
            mesh.polygon((0..<segments).map { j in
                let a = Float(j) / Float(segments) * 2 * .pi * (y > 0 ? -1 : 1)
                return [cos(a) * radius, y, sin(a) * radius]
            }, paint)
        }
        return mesh
    }

    /// Smooth all around, or with flat sides when there are eight or fewer.
    static func cone(_ radius: Float, _ height: Float, _ paint: IslandPaint, segments: Int = 16) -> IslandMesh {
        guard segments <= 8 else { return cylinder(0.0001, radius, height, paint, segments: segments) }
        var mesh = IslandMesh()
        func corner(_ j: Int) -> Vec3 {
            let a = -Float(j) / Float(segments) * 2 * .pi
            return [sin(a) * radius, -height / 2, cos(a) * radius]
        }
        for j in 0..<segments { mesh.polygon([[0, height / 2, 0], corner(j + 1), corner(j)], paint) }
        mesh.polygon((0..<segments).map { corner($0) }, paint)
        return mesh
    }

    /// A ring standing up in x and y. `arc` is how much of the circle, from +x.
    static func torus(_ radius: Float, _ tube: Float, _ paint: IslandPaint, arc: Float = 2 * .pi, segments: Int = 24, sides: Int = 8) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.grid(rows: segments, columns: sides, paint) { i, j in
            let u = arc * Float(i) / Float(segments), v = Float(j) / Float(sides) * 2 * .pi
            let n = Vec3(cos(v) * cos(u), cos(v) * sin(u), sin(v))
            return (Vec3(cos(u) * radius, sin(u) * radius, 0) + n * tube, n)
        }
        return mesh
    }

    /// A box with soft edges.
    static func box(_ width: Float, _ height: Float, _ depth: Float, _ paint: IslandPaint, round: Float = 0.02) -> IslandMesh {
        var mesh = IslandMesh()
        let half = Vec3(width, height, depth) / 2, r = min(round, half.min() * 0.9), inner = half - r
        func steps(_ h: Float) -> [Float] { [-h, -h + r, h - r, h] }
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            for side: Float in [-1, 1] {
                let us = steps(half[u]), vs = side > 0 ? steps(half[v]) : steps(half[v]).reversed()
                mesh.grid(rows: 3, columns: 3, paint) { i, j in
                    var p = Vec3.zero
                    p[axis] = half[axis] * side
                    p[u] = us[i]
                    p[v] = vs[j]
                    let q = simd_clamp(p, -inner, inner), n = simd_normalize(p - q)
                    return (q + n * r, n)
                }
            }
        }
        return mesh
    }

    /// A shape turned around the y axis. `profile` is (radius, height) from
    /// the bottom up.
    static func lathe(_ profile: [SIMD2<Float>], _ paint: IslandPaint, segments: Int = 26) -> IslandMesh {
        var mesh = IslandMesh()
        let last = profile.count - 1
        mesh.grid(rows: last, columns: segments, paint) { i, j in
            let a = Float(j) / Float(segments) * 2 * .pi
            let d = profile[min(last, i + 1)] - profile[max(0, i - 1)], n = SIMD2(d.y, -d.x)
            return ([sin(a) * profile[i].x, profile[i].y, cos(a) * profile[i].x], [sin(a) * n.x, n.y, cos(a) * n.x])
        }
        // Rows go up here, so the sides face in until they're turned around.
        mesh.flip()
        return mesh
    }

    /// Smooth points through the given ones.
    static func curve(_ points: [SIMD2<Float>], count: Int = 24) -> [SIMD2<Float>] {
        (0...count).map { (i: Int) -> SIMD2<Float> in
            let t = Float(i) / Float(count) * Float(points.count - 1), k = min(points.count - 2, Int(t)), u = t - Float(k)
            let a: SIMD2<Float> = points[max(0, k - 1)], b: SIMD2<Float> = points[k], c: SIMD2<Float> = points[k + 1], d: SIMD2<Float> = points[min(points.count - 1, k + 2)]
            let m: SIMD2<Float> = (c - a) * 0.5, n: SIMD2<Float> = (d - b) * 0.5
            let u2 = u * u, u3 = u2 * u
            let atB: Float = 2 * u3 - 3 * u2 + 1, atC: Float = 3 * u2 - 2 * u3
            let outOfB: Float = u3 - 2 * u2 + u, intoC: Float = u3 - u2
            let place = b * atB + c * atC
            return place + m * outOfB + n * intoC
        }
    }

    /// A flat outline in x and y (counterclockwise, no hollows) made `depth` thick,
    /// from z 0 forward.
    static func extruded(_ outline: [SIMD2<Float>], depth: Float, _ paint: IslandPaint) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.polygon(outline.map { [$0.x, $0.y, depth] }, paint)
        mesh.polygon(outline.reversed().map { [$0.x, $0.y, 0] }, paint)
        for (i, a) in outline.enumerated() {
            let b = outline[(i + 1) % outline.count]
            mesh.polygon([[a.x, a.y, 0], [b.x, b.y, 0], [b.x, b.y, depth], [a.x, a.y, depth]], paint)
        }
        return mesh
    }

    /// A flat circle facing +z.
    static func disc(_ radius: Float, _ paint: IslandPaint, segments: Int = 24) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.polygon((0..<segments).map { let a = Float($0) / Float(segments) * 2 * .pi; return [cos(a) * radius, sin(a) * radius, 0] }, paint)
        return mesh
    }

    /// A tube along a path.
    static func tube(_ path: [Vec3], _ radius: Float, _ paint: IslandPaint, sides: Int = 8) -> IslandMesh {
        var mesh = IslandMesh()
        mesh.grid(rows: path.count - 1, columns: sides, paint) { i, j in
            let along = simd_normalize(path[min(path.count - 1, i + 1)] - path[max(0, i - 1)])
            let side = simd_normalize(simd_cross(along, abs(along.y) > 0.9 ? [1, 0, 0] : [0, 1, 0])), up = simd_cross(side, along)
            let a = Float(j) / Float(sides) * 2 * .pi, n = side * cos(a) + up * sin(a)
            return (path[i] + n * radius, n)
        }
        return mesh
    }

    /// A pointed leaf lying flat, `length` long in z.
    static func leaf(width: Float, length: Float, _ paint: IslandPaint) -> IslandMesh {
        var mesh = IslandMesh()
        let w = width / 2, l = length / 2, lift = width * 0.16
        mesh.polygon([[0, 0, l], [w, 0, 0], [0, lift, 0]], paint)
        mesh.polygon([[w, 0, 0], [0, 0, -l], [0, lift, 0]], paint)
        mesh.polygon([[0, 0, -l], [-w, 0, 0], [0, lift, 0]], paint)
        mesh.polygon([[-w, 0, 0], [0, 0, l], [0, lift, 0]], paint)
        return mesh
    }

    private mutating func flip() {
        for i in stride(from: 0, to: indices.count, by: 3) { indices.swapAt(i + 1, i + 2) }
    }

    // MARK: Drawing

    /// The mesh for RealityKit. Its corners point into `palette`. `turned` is
    /// how far it'll be turned on the island, so snow lands on what faces up.
    @MainActor
    func resource(_ palette: IslandPalette, turned: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) -> MeshResource? {
        guard !isEmpty else { return nil }
        let columns = paints.map { palette.column($0) }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(zip(painted, normals).map { paint, normal in
            [columns[Int(paint)], clamp(turned.act(normal).y, 0.02, 0.98)]
        })
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// Part of something that's built a piece at a time.
nonisolated struct IslandPiece {
    enum Look { case solid, glass, glow }
    enum Motion { case still, wheel, flame }

    var mesh: IslandMesh
    var position: Vec3 = .zero
    var turned = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var look = Look.solid
    var motion = Motion.still
}
