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
        var isChallenge = false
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
    var props = IslandProps()
    var activities: [IslandRoutine] = []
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

    struct Flower: Hashable {
        var x: Float, z: Float
        var plot: Int
        var tall: Float, turn: Float, size: Float
        /// A second flower on the same spot, once every spot is taken.
        var isDouble = false
        var isBud = false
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
        var keepsakes = IslandKeepsakes()
    }

    /// Small trees on the back slope once the original beds are full.
    static func plot(_ index: Int) -> SIMD2<Float> {
        if index < plots.count { return plots[index] }
        let n = index - plots.count
        return [-3.15 + Float(n % 10) * 0.84, -5.05 - Float(n / 10) * 0.64]
    }

    static func layout(_ scene: IslandScene) -> Layout {
        let first = scene.plots.firstIndex(where: \.isChallenge)
        let split = first.flatMap { index in scene.order.firstIndex { $0 >= index } } ?? scene.order.count
        var layout = Layout(), counts: [Int: Int] = [:], oldTrees = 0
        for (n, plot) in scene.order.enumerated() {
            counts[plot, default: 0] += 1
            if counts[plot]! % tasksPerTree == 0, layout.trees.count < grove.count {
                let remaining = scene.plots[plot].tasks - counts[plot, default: 0]
                layout.trees.append(Tree(at: grove[layout.trees.count], plot: plot, tasks: 8 + remaining))
                if n < split { oldTrees += 1 }
            }
        }
        // Replay the original goal garden first. Adding a plot or earning
        // the mat must never reshuffle any of its flowers.
        var blocked = layout.trees.prefix(oldTrees).map { SIMD3<Float>($0.at.x, $0.at.y, 0.42) }
        for i in 0..<(first ?? scene.plots.count) {
            let home = plots[i % plots.count]
            blocked.append([home.x, home.y, i == 0 ? 0.8 : 0.5])
        }
        let hasLand = scene.shows(.land)
        for item in IslandItem.allCases where item.info.room > 0 && scene.shows(item) {
            let spot = item.spot(hasLand: hasLand)
            blocked.append([spot.x, spot.z, item.info.room + 0.12])
        }
        var free = spots.filter { spot in !blocked.contains { hypot2($0.x - spot.x, $0.y - spot.z) < $0.z } }
        var used: [Flower] = [], next = 0, keepingGoals = true
        func plant(_ plot: Int) {
            if free.isEmpty {
                guard !used.isEmpty else { return }
                var again = used[next % used.count]
                let round = next / used.count
                if keepingGoals && round > 0 { return }
                next += 1
                again.isDouble = true
                again.plot = plot
                if round == 0 && keepingGoals {
                    again.x += 0.07
                    again.z += 0.05
                } else {
                    // Short flowers around the foot of the stem. Fill the
                    // outer ring first, then tuck smaller ones in the gaps.
                    let angle = 1.2 + again.turn * 0.12 + Float(round) * 2.39996
                    let radius: Float = round < 8 ? 0.148 : round < 16 ? 0.083 : 0.117 + 0.026 * sin(Float(round) * 1.7)
                    again.x += cos(angle) * radius
                    again.z += sin(angle) * radius
                    again.tall *= round < 8 ? 0.36 : round < 16 ? 0.28 : 0.22
                    again.size = round < 8 ? 0.046 : round < 16 ? 0.029 : 0.019
                    again.isBud = true
                }
                layout.flowers.append(again)
                return
            }
            let home = keepingGoals ? plots[plot % plots.count] : self.plot(plot)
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
        for plot in scene.order.prefix(split) { plant(plot) }
        guard first != nil else { return layout }
        let keepsakes = IslandKeepsakes(scene, keeping: layout.flowers)
        layout.keepsakes = keepsakes
        // Keep the future locations free too. The next prop must not
        // displace flowers earned before it.
        let places = IslandKeepsakes.garden
        func clear(_ f: Flower) -> Bool {
            let point = SIMD2<Float>(f.x, f.z)
            return !places.contains { $0.contains(point, margin: 0.36) }
                && !IslandLand.path.enumerated().contains { i, p in
                    distance(point, p + [0.16, 0]) < 0.44 || (i % 2 == 1 && distance(point, p + [-0.2, 0.1]) < 0.34)
                }
                && !plots.contains { distance(point, $0) < ($0 == plots[0] ? 0.8 : 0.5) }
                && !grove.contains { distance(point, $0) < 0.42 }
        }
        free.removeAll { !clear($0) }
        used.removeAll { !clear($0) }
        next = 0
        keepingGoals = false
        // An older garden could have more saved checks than drawable
        // flowers. Keep those it drew and add the remaining ones as buds.
        for plot in scene.order.dropFirst(layout.flowers.count) { plant(plot) }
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
