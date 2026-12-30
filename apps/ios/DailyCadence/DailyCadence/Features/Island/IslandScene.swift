import Foundation
import simd

/// Everything needed to draw one island. It says what's there, not how to
/// draw it, and it's worked out from finished tasks and what's been built.
nonisolated struct IslandScene: Equatable {
    /// One goal's place on the island: its tree and flowers.
    struct Plot: Equatable {
        var tasks: Int
        var flower: String
        var fruit: String
    }

    struct Built: Equatable {
        var item: IslandItem
        var tint: String
    }

    struct Build: Equatable {
        var item: IslandItem
        var tint: String
        var done: Int
        var needed: Int
        /// Shown finished while someone is choosing.
        var isPreview = false
    }

    var style = IslandStyle(seed: 1)
    var plots: [Plot] = []
    /// Which plot each finished task belongs to, oldest first.
    var order: [Int] = []
    var built: [Built] = []
    var build: Build?
    var look = IslandLook()
    var sky = IslandSky()
    /// Things from someone's goals their little person does now and then.
    var hobbies: Set<Hobby> = []

    enum Hobby: CaseIterable { case run, read, lift, stretch }

    func has(_ item: IslandItem) -> Bool { built.contains { $0.item == item } }
    func shows(_ item: IslandItem) -> Bool { has(item) || build?.item == item }
}

/// Where trees and flowers go.
///
/// Every finished task gets a flower on the nearest free spot to its goal's
/// tree, in the order the tasks were done, so nothing jumps around later.
/// Every 25 tasks on a goal also plant another tree.
nonisolated enum IslandGarden {
    static let tasksPerTree = 25

    /// The first is the big one in the middle.
    static let plots: [SIMD2<Float>] = [
        [1.75, 0.55], [-3.55, 0.75], [3.3, -1.6], [0.75, -3.15], [-2.6, 2.7], [4.3, -3.2], [-4.7, -2.0], [0.5, -4.6], [-5.9, -3.4], [3.0, -4.3], [-4.8, -4.5], [5.2, -4.5],
    ]
    static let grove: [SIMD2<Float>] = [
        [1.6, -5.9], [-0.7, -5.4], [4.1, -5.7], [-3.7, -6.0], [0.3, -6.6], [-6.2, -5.1], [5.3, -6.3], [-1.6, -6.9], [3.6, -7.3], [-5.1, -6.7],
        [1.5, -7.6], [-6.6, -2.4], [-3.6, -7.4], [2.7, -6.6], [-2.4, -4.6],
    ]

    struct Flower: Equatable {
        var x: Float, z: Float
        var plot: Int
        var tall: Float, turn: Float, size: Float
        /// A second flower on the same spot, once every spot is taken.
        var isDouble = false
    }

    struct Tree: Equatable {
        var at: SIMD2<Float>
        var plot: Int
        /// How many tasks it has had.
        var tasks: Int
    }

    struct Layout: Equatable {
        var flowers: [Flower] = []
        var trees: [Tree] = []
    }

    static func plot(_ index: Int) -> SIMD2<Float> { plots[index % plots.count] }

    static func layout(_ scene: IslandScene) -> Layout {
        var layout = Layout(), counts: [Int: Int] = [:], ends: [(Int, Int)] = []
        for (n, plot) in scene.order.enumerated() {
            counts[plot, default: 0] += 1
            if counts[plot]! % tasksPerTree == 0, layout.trees.count < grove.count {
                layout.trees.append(Tree(at: grove[layout.trees.count], plot: plot, tasks: 0))
                ends.append((n, plot))
            }
        }
        // Later tasks on the same goal help its newest trees grow.
        for i in layout.trees.indices {
            layout.trees[i].tasks = 8 + scene.order[(ends[i].0 + 1)...].count { $0 == ends[i].1 }
        }

        var blocked: [SIMD3<Float>] = layout.trees.map { [$0.at.x, $0.at.y, 0.42] }
        for i in scene.plots.indices { blocked.append([plot(i).x, plot(i).y, i == 0 ? 0.8 : 0.5]) }
        let hasLand = scene.shows(.land)
        for item in IslandItem.allCases where item.info.room > 0 && scene.shows(item) {
            let spot = item.spot(hasLand: hasLand)
            blocked.append([spot.x, spot.z, item.info.room + 0.12])
        }
        var free = spots.filter { spot in !blocked.contains { hypot2($0.x - spot.x, $0.y - spot.z) < $0.z } }
        var used: [Flower] = []
        for plot in scene.order {
            if free.isEmpty {
                // Every spot has one. Go around again with a second flower.
                guard !used.isEmpty else { break }
                var again = used.removeFirst()
                again.isDouble = true
                again.x += 0.07
                again.z += 0.05
                again.plot = plot
                layout.flowers.append(again)
                continue
            }
            let home = self.plot(plot)
            var best = 0, nearest = Float.infinity
            for (i, spot) in free.enumerated() {
                // Spots in front of the tree come first: that's where you look.
                let d = hypot2(spot.x - home.x, spot.z - home.y) - 0.3 * (spot.z - home.y)
                if d < nearest { (best, nearest) = (i, d) }
            }
            var flower = free.remove(at: best)
            flower.plot = plot
            layout.flowers.append(flower)
            used.append(flower)
        }
        return layout
    }

    /// Every place a flower can grow, clear of the path, the house and bushes.
    static let spots: [Flower] = {
        var random = IslandRandom(77), found: [Flower] = []
        let keep: [SIMD3<Float>] = [
            [2.75, 1.75, 0.5], [-3.05, -1.9, 0.6], [0.35, -1.75, 0.5], [2.6, -2.7, 0.5], [-3.9, -0.3, 0.45], [-0.15, -3.7, 0.5],
            [0.2, 2.45, 0.6], [-2.35, 0.55, 0.25], [-0.1, 0.6, 0.4],
        ] + IslandLand.path.map { [$0.x, $0.y, 0.3] }
        func add(_ center: SIMD2<Float>, _ patch: IslandLand.Patch, count: Int, spread: Float) {
            for n in 0..<count {
                let a = Float(n) * 2.4, r = spread * (Float(n) + 0.5).squareRoot()
                let x = center.x + cos(a) * r + random.next(-0.07...0.07), z = center.y + sin(a) * r + random.next(-0.07...0.07)
                let tall = random.next(0.22...0.34), turn = random.next(0...6), size = random.next(1.8...2.4)
                let edge = hypot2(x - patch.center.x, z - patch.center.y) - patch.grass * IslandLand.outline(atan2(z - patch.center.y, x - patch.center.x), patch.shape)
                guard edge < -0.4, !keep.contains(where: { hypot2(x - $0.x, z - $0.y) < $0.z }), !(abs(x + 1.55) < 1.75 && abs(z + 1.35) < 1.6),
                      found.allSatisfy({ hypot2($0.x - x, $0.z - z) > 0.3 }), IslandLand.rise(x, z) < 0.02 else { continue }
                found.append(Flower(x: x, z: z, plot: 0, tall: tall, turn: turn, size: size))
            }
        }
        add(.zero, IslandLand.main, count: 260, spread: 0.28)
        for patch in IslandLand.meadow { add(patch.center, patch, count: 200, spread: 0.3) }
        return found
    }()
}
