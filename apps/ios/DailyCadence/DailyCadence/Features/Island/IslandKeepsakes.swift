import simd

/// Leave the cottage path and the kittens' resting places open. If a build
/// or an older flower already has the spot, use the little pier by the bridge.
nonisolated struct IslandKeepsakes: Hashable {
    struct Place: Hashable {
        let at: SIMD2<Float>
        let half: SIMD2<Float>

        func contains(_ point: SIMD2<Float>, margin: Float) -> Bool {
            let d = simd_max(simd_abs(point - at) - half, .zero)
            return length(d) < margin
        }

        var onPier: Bool { at.x > 4.7 }
        var base: Vec3 { [at.x, onPier ? IslandKeepsakes.deck : 0, at.y] }
    }

    var mat: Place?
    var table: Place?
    var bench: Place?
    var books: Place?
    var places: [Place] { [mat, table, bench, books].compactMap { $0 } }

    // A shallow step above the highest grass along the straight edge.
    private static let deck: Float = 0.055
    var hasPier: Bool { mat?.onPier == true || table?.onPier == true || bench?.onPier == true }

    func stepHeight(at point: SIMD2<Float>) -> Float {
        guard hasPier, point.x < 7.27, point.y < 2.75 else { return 0 }
        return Self.deck * smooth(4.22, 4.36, point.x) * smooth(0.11, 0.24, point.y)
    }

    private static let exercise = Place(at: [-1.13, 2.77], half: [0.82, 0.56])
    private static let drinks = Place(at: [2.96, 2.21], half: [0.43, 0.24])
    private static let seat = Place(at: [-3.35, 2.09], half: [0.5, 0.27])
    // Just inside the ring of stones, clear of both the trunk and flowers.
    private static let stack = Place(at: IslandGarden.plot(0) + [0.34, 0.26], half: [0.16, 0.115])
    // Leave a clear view of the weights from the front of the mat.
    private static let matView = Place(at: exercise.at + [0, 0.375], half: exercise.half + [0, 0.375])
    static let garden = [matView, drinks, seat, stack]

    init() {}

    init(_ scene: IslandScene, keeping flowers: [IslandGarden.Flower]) {
        func spot(_ place: Place, spare: SIMD2<Float>, near: [IslandItem]) -> Place {
            let taken = near.contains(where: scene.shows) || flowers.contains { place.contains([$0.x, $0.z], margin: 0.24) }
            return taken ? Place(at: spare, half: place.half) : place
        }
        if scene.props.mat {
            mat = spot(Self.exercise, spare: [5.76, 1.94], near: [.fire, .lights, .fence, .flag])
        }
        if scene.props.water {
            table = spot(Self.drinks, spare: [6.68, 0.62],
                         near: [.bench, .tea, .blanket, .tent, .veg, .swing, .hammock, .well, .pond, .scope, .scarecrow, .lights])
        }
        if scene.props.bench {
            bench = spot(Self.seat, spare: [5.35, 0.6], near: [.fence, .statue])
        }
        if scene.props.books > 0 { books = Self.stack }
    }

    /// Kittens can still follow the person, but stop on the bank before
    /// the pier and keep their resting places clear of equipment.
    func roomForCat(_ point: SIMD2<Float>) -> Bool {
        guard mat != nil || table != nil || bench != nil || books != nil else { return true }
        if point.x > 4.35 && point.y > 0 && point.x < 7.4 && hasPier { return false }
        return !places.contains { $0.contains(point, margin: 0.21) }
    }

    /// One static mesh for everything earned. Only the jar needs glass.
    func pieces(_ props: IslandProps, style: IslandStyle) -> IslandWorld.Pieces {
        var mesh = IslandMesh(), glass = IslandMesh()
        let wood = IslandPaint(style.wood[0]), trim = IslandPaint(style.wood[2]), cream = IslandPaint("#fff2df")
        let pink = IslandPaint(style.tint("#d9688a", style.twist(.blanket))), dark = IslandPaint("#a63d62")
        if hasPier {
            for i in 0..<12 {
                mesh.add(.box(2.98, 0.085, 0.208, i % 2 == 0 ? wood : IslandPaint(style.wood[1]), round: 0.012),
                         at: [5.78, Self.deck - 0.0425, 0.28 + Float(i) * 0.215])
            }
            for x in [4.54, 7.05] as [Float] {
                for z in [0.33, 2.58] as [Float] {
                    mesh.add(.cylinder(0.085, 0.105, 0.86, trim, segments: 10), at: [x, -0.38, z])
                }
            }
        }
        if let mat {
            let base = mat.base
            mesh.add(.box(1.5, 0.034, 0.69, pink, round: 0.014), at: base + [0, 0.017, 0])
            mesh.add(.box(1.4, 0.012, 0.6, IslandPaint("#f7b3c7")), at: base + [0, 0.037, 0])
            mesh.add(.cylinder(0.076, 0.076, 0.69, pink, segments: 16), at: base + [0.73, 0.084, 0], turned: euler(.pi / 2, 0, 0))
            for x in [-0.14, 0.14] as [Float] {
                mesh.add(.cylinder(0.018, 0.018, 0.21, cream, segments: 8), at: base + [x, 0.065, 0.48], turned: euler(0, 0, .pi / 2))
                for side in [-0.095, 0.095] as [Float] {
                    mesh.add(.cylinder(0.065, 0.065, 0.055, dark, segments: 8), at: base + [x + side, 0.065, 0.48], turned: euler(0, 0, .pi / 2))
                }
            }
        }
        if let table {
            let base = table.base
            mesh.add(.box(0.84, 0.06, 0.46, wood, round: 0.02), at: base + [0, 0.435, 0])
            for x in [-0.35, 0.35] as [Float] {
                for z in [-0.16, 0.16] as [Float] { mesh.add(.box(0.055, 0.42, 0.055, trim), at: base + [x, 0.21, z]) }
            }
            let jar = base + Vec3(-0.18, 0.465, 0)
            mesh.add(.cylinder(0.13, 0.13, 0.25, IslandPaint("#9fd3e6", snow: 0), segments: 18), at: jar + [0, 0.13, 0])
            glass.add(.cylinder(0.145, 0.145, 0.36, cream, segments: 18), at: jar + [0, 0.18, 0])
            mesh.add(.cylinder(0.15, 0.15, 0.036, pink, segments: 18), at: jar + [0, 0.37, 0])
            mesh.add(.sphere(0.035, dark), at: jar + [0, 0.41, 0])
            for x in [0.1, 0.265] as [Float] {
                mesh.add(.cylinder(0.058, 0.047, 0.13, cream), at: base + [x, 0.53, 0])
                mesh.add(.cylinder(0.051, 0.051, 0.009, pink), at: base + [x, 0.596, 0])
            }
        }
        if let bench {
            let base = bench.base
            for z in [-0.12, 0, 0.12] as [Float] { mesh.add(.box(0.94, 0.05, 0.11, wood, round: 0.012), at: base + [0, 0.315, z]) }
            for x in [-0.38, 0.38] as [Float] {
                mesh.add(.box(0.065, 0.3, 0.28, trim), at: base + [x, 0.15, 0])
            }
            for x in [-0.39, -0.24] as [Float] {
                mesh.add(.box(0.13, 0.03, 0.23, cream, round: 0.012), at: base + [x, 0.016, 0.15])
                mesh.add(.sphere(0.067, pink, scale: [1, 0.83, 1.6], segments: 12), at: base + [x, 0.063, 0.145])
                for z in [0.13, 0.16] as [Float] { mesh.add(.box(0.078, 0.012, 0.012, cream), at: base + [x, 0.116, z]) }
            }
        }
        if let books {
            var random = IslandRandom(style.seed &+ 405)
            for i in 0..<props.books {
                let base = Vec3(books.at.x, 0.08 + Float(i) * 0.068, books.at.y)
                let turn = euler(0, random.next(-0.21...0.21), 0)
                let cover = random.pick([pink, dark, trim, IslandPaint("#6f8f7c"), IslandPaint("#f3c65f")])
                mesh.add(.box(0.28, 0.048, 0.19, cream), at: base + [0, 0.034, 0], turned: turn)
                for y in [0.006, 0.062] as [Float] { mesh.add(.box(0.3, 0.012, 0.205, cover), at: base + [0, y, 0], turned: turn) }
            }
        }
        return IslandWorld.Pieces(solid: mesh, glass: glass)
    }
}
