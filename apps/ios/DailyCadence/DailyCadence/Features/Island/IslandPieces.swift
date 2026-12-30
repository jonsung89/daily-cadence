import Foundation
import simd

/// Turns the shapes in `island-items.json` into pieces, in the order they go
/// up. Each entry there is one simple shape: its sizes, its paint, where it
/// goes and how it's turned.
nonisolated enum IslandPieces {
    private struct Shape: Decodable {
        var box, pole, ball, cone, ring, hull, sails: [Float]?
        var paint: String?
        var at: [Float]
        var turn: [Float]?
        var sides: Int?
        /// Turns a cone with few sides before it's tilted.
        var spin: Float?
        /// Turns the whole shape around the upright axis, last.
        var around: Float?
        var look: String?
        var motion: String?
    }

    private static let shapes: [String: [Shape]] = {
        guard let url = Bundle.main.url(forResource: "island-items", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [Shape]].self, from: data)) ?? [:]
    }()

    static func pieces(_ item: IslandItem, tint: String, style: IslandStyle) -> [IslandPiece] {
        let main = item.info.hasColor ? style.tint(tint, style.twist(item)) : tint
        return (shapes[item.rawValue] ?? []).map { shape in
            var piece = IslandPiece(mesh: mesh(shape, main: main, style: style), position: Vec3(shape.at[0], shape.at[1], shape.at[2]))
            if let turn = shape.turn { piece.turned = euler(turn[0], turn[1], turn[2]) }
            if let around = shape.around { piece.turned = euler(0, around, 0) * piece.turned }
            piece.look = shape.look == "glass" ? .glass : shape.look == "glow" ? .glow : .solid
            piece.motion = shape.motion == "wheel" ? .wheel : shape.motion == "flame" ? .flame : .still
            return piece
        }
    }

    private static func paint(_ name: String?, main: String, style: IslandStyle) -> IslandPaint {
        switch name ?? "" {
        case "main": IslandPaint(main)
        case "wood0": IslandPaint(style.wood[0])
        case "wood1": IslandPaint(style.wood[1])
        case "wood2": IslandPaint(style.wood[2])
        case "wood3": IslandPaint(style.wood[3])
        case "trim": IslandPaint(style.trim)
        case "door": IslandPaint(style.door)
        case "": IslandPaint("#ffffff", snow: 0)
        default: IslandPaint(name ?? "#ffffff")
        }
    }

    private static func mesh(_ shape: Shape, main: String, style: IslandStyle) -> IslandMesh {
        let paint = paint(shape.paint, main: main, style: style)
        if let s = shape.box { return .box(s[0], s[1], s[2], paint, round: min(0.02, min(s[0], s[1], s[2]) * 0.3)) }
        if let s = shape.pole { return .cylinder(s[0], s[1], s[2], paint, segments: shape.sides ?? (max(s[0], s[1]) < 0.05 ? 8 : 20)) }
        if let s = shape.ball { return .sphere(1, paint, scale: [s[0], s[1], s[2]], segments: max(s[0], s[1], s[2]) < 0.05 ? 10 : 20) }
        if let s = shape.cone { return IslandMesh.cone(s[0], s[1], paint, segments: shape.sides ?? 16).moved(.zero, turned: euler(0, shape.spin ?? 0, 0)) }
        if let s = shape.ring { return .torus(s[0], s[1], paint, segments: 20) }
        if let s = shape.hull { return bowl([s[0], s[1], s[2]], paint) }
        if shape.sails != nil {
            var mesh = IslandMesh()
            for i in 0..<4 {
                let turn = euler(0, 0, Float(i) * .pi / 2)
                mesh.add(.box(0.2, 0.95, 0.03, IslandPaint(style.trim), round: 0.01), at: turn.act([0.1, 0.6, 0]), turned: turn)
                mesh.add(.box(0.04, 1.05, 0.04, IslandPaint(style.wood[2]), round: 0.01), at: turn.act([0, 0.52, 0.01]), turned: turn)
            }
            mesh.add(.sphere(0.09, paint, segments: 14))
            return mesh
        }
        return IslandMesh()
    }

    /// The bottom half of a sphere, seen from both sides.
    static func bowl(_ size: Vec3, _ paint: IslandPaint) -> IslandMesh {
        var mesh = IslandMesh.dome(1, paint, scale: size, segments: 26, from: .pi / 2, to: .pi)
        let inner = size * 0.94
        mesh.grid(rows: 7, columns: 26, paint) { i, j in
            let down = Float.pi / 2 + Float.pi / 2 * Float(i) / 7, around = Float(j) / 26 * 2 * .pi
            let n = Vec3(cos(around) * sin(down), cos(down), sin(around) * sin(down))
            return (n * inner, -n / inner)
        }
        mesh.grid(rows: 1, columns: 26, paint) { i, j in
            let a = -Float(j) / 26 * 2 * .pi, s = i == 0 ? inner : size
            return ([cos(a) * s.x, 0, sin(a) * s.z], [0, 1, 0])
        }
        return mesh
    }

    /// A small extra that sits beside something: flowers, mushrooms, stones, a
    /// gnome, a pinwheel or a snail.
    static func extra(_ kind: Int) -> IslandMesh {
        var mesh = IslandMesh()
        func paint(_ hex: String) -> IslandPaint { IslandPaint(hex) }
        switch kind {
        case 0:
            mesh.add(.cylinder(0.07, 0.05, 0.1, paint("#b9623f")), at: [0, 0.05, 0])
            mesh.add(.cylinder(0.008, 0.008, 0.12, paint("#6d9e54"), segments: 6), at: [0, 0.14, 0])
            for i in 0..<5 { mesh.add(.sphere(0.026, paint("#e58fa0"), segments: 8), at: [cos(Float(i) * 1.257) * 0.032, 0.2 + sin(Float(i) * 1.257) * 0.032, 0.01]) }
            mesh.add(.sphere(0.018, paint("#f2c64b"), segments: 8), at: [0, 0.2, 0.025])
        case 1:
            for (x, z, s) in [(0, 0, 1), (0.1, 0.05, 0.7), (-0.07, 0.08, 0.55)] as [(Float, Float, Float)] {
                mesh.add(.cylinder(0.02 * s, 0.027 * s, 0.09 * s, paint("#f7efe2")), at: [x, 0.045 * s, z])
                mesh.add(.sphere(0.062 * s, paint("#c8553d"), scale: [1, 0.7, 1], segments: 14), at: [x, 0.09 * s, z])
                mesh.add(.sphere(0.013 * s, paint("#ffffff"), segments: 6), at: [x + 0.02 * s, 0.125 * s, z + 0.035 * s])
            }
        case 2:
            for (i, (y, r)) in ([(0.035, 0.08), (0.095, 0.06), (0.14, 0.042)] as [(Float, Float)]).enumerated() {
                mesh.add(.sphere(r, paint(["#a9a39b", "#c9c1b6", "#8f8a84"][i]), scale: [1, 0.55, 1], segments: 12), at: [r * 0.1, y, 0])
            }
        case 3:
            mesh.add(.cylinder(0.05, 0.075, 0.12, paint("#4a5a80")), at: [0, 0.06, 0])
            mesh.add(.sphere(0.05, paint("#f3cfae"), segments: 14), at: [0, 0.15, 0])
            mesh.add(.sphere(0.045, paint("#f7f2e8"), segments: 12), at: [0, 0.115, 0.03])
            mesh.add(.cone(0.056, 0.14, paint("#c8553d"), segments: 14), at: [0, 0.24, 0])
            mesh.add(.sphere(0.013, paint("#e8a98c"), segments: 8), at: [0, 0.152, 0.05])
        case 4:
            mesh.add(.cylinder(0.008, 0.01, 0.34, paint("#f7efe2"), segments: 6), at: [0, 0.17, 0])
            for i in 0..<4 {
                let a = Float(i) * 1.571 + 0.5
                mesh.add(.sphere(0.05, paint(["#e58f70", "#f2c64b", "#8fb6d6", "#8fbf62"][i]), scale: [1, 1, 0.25], segments: 10), at: [cos(a) * 0.052, 0.34 + sin(a) * 0.052, 0.015])
            }
            mesh.add(.sphere(0.016, paint("#ffffff"), segments: 8), at: [0, 0.34, 0.035])
        default:
            mesh.add(.sphere(0.05, paint("#e8b86b"), scale: [1, 1, 0.7], segments: 14), at: [-0.01, 0.06, 0])
            mesh.add(.sphere(0.035, paint("#f3dcb8"), scale: [1.9, 0.6, 0.8], segments: 10), at: [0.05, 0.025, 0])
            for z in [-0.014, 0.014] as [Float] { mesh.add(.cylinder(0.004, 0.004, 0.05, paint("#f3dcb8"), segments: 5), at: [0.1, 0.055, z]) }
        }
        return mesh
    }
}
