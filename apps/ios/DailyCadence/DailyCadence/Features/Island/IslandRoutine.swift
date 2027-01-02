import simd

/// Things they do because someone checked off a task today.
nonisolated enum IslandRoutine: String {
    case lift, jacks, stretch, pushups, jog, walk, read, water, breathe, sleep, journal, photo, tea, fish

    static func forTask(_ kind: ChallengeTask.Kind) -> [Self] {
        switch kind {
        case .workout: [.lift, .jacks, .stretch, .pushups]
        case .walk, .outdoorWorkout: [.walk, .jog]
        case .read: [.read]
        case .water: [.water]
        case .mindful: [.breathe]
        case .sleep: [.sleep]
        case .journal: [.journal]
        case .photo: [.photo]
        case .noAlcohol: [.tea]
        case .noSpend: [.fish]
        default: []
        }
    }

    func suits(_ sky: IslandSky) -> Bool {
        let dry = sky.weather != .rain && sky.weather != .snow
        switch self {
        case .sleep: return sky.hour >= 21 || sky.hour < 5
        case .tea, .breathe: return true
        case .fish: return IslandActivity.fishing.suits(sky, hasBench: false)
        case .read, .journal, .water: return dry
        case .photo: return sky.weather != .rain && !sky.isDark
        default: return dry && !sky.isDark
        }
    }
}

extension IslandLife {
    /// All routes to the pier use the shore end of the bridge. Leave the
    /// middle aisle clear between the mat and the bench.
    private func visit(_ place: IslandKeepsakes.Place, at spot: SIMD2<Float>, from: String, then step: Step) {
        var path = [spot]
        if place.onPier {
            path = [[4.4, 0.15], [4.72, 1.1], [spot.x, 1.1], spot]
        }
        perform([(place.onPier ? "bank" : from, Step(path: path, carry: .nothing, speed: 1.22)), (nil, step)])
    }

    func play(_ routine: IslandRoutine) {
        let props = world.keepsakes
        switch routine {
        case .lift, .jacks, .stretch, .pushups:
            guard let mat = props.mat else { return }
            let step: Step
            switch routine {
            case .lift: step = Step(act: .weights, seconds: 5.4, face: 0.12, carry: .tool(.weights))
            case .jacks: step = Step(act: .jacks, seconds: 4.8, face: 0.12, carry: .nothing)
            case .pushups: step = Step(act: .pushups, seconds: 6.4, face: .pi / 2, carry: .nothing)
            default: step = Step(act: .stretch, seconds: 6, face: 0.1, carry: .nothing)
            }
            visit(mat, at: mat.at + [routine == .pushups ? -0.42 : 0, 0], from: "camp", then: step)
        case .walk, .jog:
            var out = ["path", "mid", "front"].map(Self.named)
            out += [[1.55, 1.48], [2.46, 1.04], [3.18, 0.51], [3.25, -0.22], Self.named("bank")]
            if world.scene.has(.bridge) { out += ["bridge", "bend", "isle"].map(Self.named) }
            let lap = out + out.dropLast().reversed()
            perform([("door", Step(path: lap, act: .look, seconds: 1.3, carry: .nothing, speed: routine == .walk ? 0.9 : 1.8))])
        case .water:
            guard let table = props.table else { return }
            let stand = table.at + (table.onPier ? [0, 0.54] : [-0.73, 0])
            visit(table, at: stand, from: "front", then: Step(act: .drink, seconds: 5.6, face: -0.25, carry: .tool(.glass)))
        case .read, .journal:
            let write = routine == .journal
            let step = Step(act: write ? .write : .benchRead, seconds: 7, face: 0.12, carry: .tool(write ? .journal : .book))
            if let bench = props.bench {
                visit(bench, at: bench.at + [0.1, 0.12], from: "edge", then: step)
            } else if world.scene.has(.bench) {
                var sitting = step
                sitting.face = -0.45
                perform([("tree", Step(path: [[2.62, 1.98]], carry: .nothing)), (nil, sitting)])
            } else if write {
                perform([("yard", Step(carry: .nothing)), (nil, Step(act: .write, seconds: 7, face: 0.1, carry: .tool(.journal)))])
            } else {
                perform([("pour", Step(carry: .nothing)), (nil, Step(act: .read, seconds: 7, face: 0.12, carry: .tool(.book)))])
            }
        case .breathe:
            let step = Step(act: .breathe, seconds: 9, face: IslandCamera.View.home.yaw, carry: .nothing)
            if let mat = props.mat {
                visit(mat, at: mat.at, from: "camp", then: step)
            } else {
                perform([("yard", step)])
            }
        case .sleep:
            var rest = Float.greatestFiniteMagnitude
            #if DEBUG
            if repeating == .sleep { rest = 3 }
            #endif
            perform([("door", Step(act: .lightsOut, seconds: 1.8, face: 0.25, carry: .tool(.lamp))),
                     (nil, Step(path: [[-1.5, 0.14]], act: .home, seconds: rest, face: .pi, carry: .nothing))])
        case .photo:
            perform([("front", Step(carry: .nothing)), (nil, Step(act: .photo, seconds: 4.5, face: 0.32, carry: .tool(.camera)))])
        case .tea:
            perform([("door", Step(carry: .nothing)), (nil, Step(act: .tea, seconds: 6.4, face: 0.3, carry: .tool(.tea)))])
        case .fish: fun.start(.fishing)
        }
    }
}
