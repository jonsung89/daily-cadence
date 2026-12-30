import Foundation
import simd

/// Everything someone can build on their island.
nonisolated enum IslandItem: String, CaseIterable, Codable, Identifiable {
    case bench, fire, blanket, birdhouse, fence, bunny
    case lights, parasol, castle, bridge, veg, hen
    case land, tent, pond, dog, hive, hammock
    case dock, raft, surf, flag, tea, statue
    case windmill, lighthouse, balloon, greenhouse, well, scope, swing, scarecrow

    var id: String { rawValue }

    struct Info {
        var name: String
        /// How many tasks it takes at three a week.
        var tasks: Int
        var line: String
        var spot: Vec3
        /// Where it moves once there's more land.
        var landSpot: SIMD2<Float>?
        /// How much room it takes. 0 for things off the grass.
        var room: Float = 0
        /// Where to stand while building it.
        var stand: SIMD2<Float>?
        var turn: Float = 0
        var isPet = false
        var bobs = false
        /// Whether its main color can be picked.
        var hasColor = true
    }

    var info: Info {
        let y = IslandLand.grass
        switch self {
        case .bench: return Info(name: "Bench", tasks: 8, line: "A place to sit under your tree.", spot: [2.75, y, 1.75], room: 0.6, stand: [2.3, 2.3], turn: -0.45, hasColor: false)
        case .fire: return Info(name: "Campfire", tasks: 8, line: "Somewhere warm for the evenings.", spot: [-1.6, y, 2.5], room: 0.5, stand: [-1.12, 2.12], hasColor: false)
        case .fence: return Info(name: "Fence", tasks: 16, line: "White pickets along the front.", spot: [-2.3, y, 3.1], hasColor: false)
        case .lights: return Info(name: "Lanterns", tasks: 16, line: "Three of them, lit when it gets dark.", spot: [1.6, y, 1.8], hasColor: false)
        case .bridge: return Info(name: "Bridge", tasks: 28, line: "It reaches a new little island.", spot: [6.25, y - 0.02, -0.6], turn: 0.06, hasColor: false)
        case .land: return Info(name: "More land", tasks: 36, line: "Your island grows, with room for more trees.", spot: [-7.3, 0, 1.3], hasColor: false)
        case .blanket: return Info(name: "Picnic", tasks: 8, line: "Bread, jam and nowhere to be.", spot: [1.5, y, 3.1], room: 0.5)
        case .tea: return Info(name: "Tea table", tasks: 8, line: "Room for one more.", spot: [3.15, y, 2.65], room: 0.42)
        case .hammock: return Info(name: "Hammock", tasks: 16, line: "For doing nothing, properly.", spot: [2.2, y, 3.05], landSpot: [-9.2, 1.5], room: 0.75)
        case .swing: return Info(name: "Swing", tasks: 16, line: "It creaks a little. That's the charm.", spot: [2.3, y, 3.0], landSpot: [-8.5, 3.0], room: 0.6)
        case .tent: return Info(name: "Tent", tasks: 16, line: "Campfire not included, but it helps.", spot: [2.25, y, 2.95], landSpot: [-5.7, -0.15], room: 0.7)
        case .veg: return Info(name: "Veggie patch", tasks: 8, line: "Carrots, cabbages, one surprise.", spot: [2.6, y, 2.95], landSpot: [-6.75, 3.15], room: 0.6)
        case .hive: return Info(name: "Beehive", tasks: 8, line: "They'll find your flowers.", spot: [3.75, y, 1.35], room: 0.35)
        case .birdhouse: return Info(name: "Birdhouse", tasks: 8, line: "Someone has already moved in.", spot: [4.0, y, 0.75], room: 0.28)
        case .scarecrow: return Info(name: "Scarecrow", tasks: 8, line: "Terrible at his job. Great company.", spot: [2.3, y, 2.9], landSpot: [-5.1, 2.5], room: 0.35)
        case .pond: return Info(name: "Duck pond", tasks: 16, line: "Two ducks. They have opinions.", spot: [2.15, y, 3.0], landSpot: [-7.35, 1.45], room: 0.75)
        case .well: return Info(name: "Wishing well", tasks: 16, line: "One wish per visit. House rules.", spot: [2.25, y, 2.95], landSpot: [-5.95, 1.35], room: 0.5)
        case .greenhouse: return Info(name: "Greenhouse", tasks: 28, line: "Warm in January.", spot: [2.35, y, -2.9], landSpot: [-7.6, -0.7], room: 0.85)
        case .dock: return Info(name: "Dock", tasks: 28, line: "Sit on the end. Feet in.", spot: [3.35, 0.1, 5.2], stand: [2.9, 4.05], turn: -0.5)
        case .raft: return Info(name: "Rowboat", tasks: 16, line: "There's a second oar somewhere.", spot: [5.05, 0.1, 4.7], stand: [3.6, 3.1], turn: 0.7, bobs: true)
        case .parasol: return Info(name: "Beach chair", tasks: 8, line: "The good spot, saved for you.", spot: [2.05, 0.06, 4.65], stand: [0.6, 4.0])
        case .castle: return Info(name: "Sandcastle", tasks: 8, line: "High tide has been very polite.", spot: [0.95, 0.11, 4.9], stand: [1.5, 4.0])
        case .surf: return Info(name: "Surfboards", tasks: 8, line: "Mostly for leaning on.", spot: [4.35, 0.13, 3.05], stand: [3.4, 2.75])
        case .lighthouse: return Info(name: "Lighthouse", tasks: 28, line: "Everyone can find you now.", spot: [8.7, 0, -5.6], stand: [3.6, -1.0])
        case .windmill: return Info(name: "Windmill", tasks: 28, line: "Turns faster when it's breezy.", spot: [-3.35, y, -2.75], room: 0.6, stand: [-2.6, 0.9])
        case .balloon: return Info(name: "Hot-air balloon", tasks: 28, line: "Tied down. For now.", spot: [-9.4, 2.5, -3.2], stand: [-2.7, 0.9], bobs: true)
        case .scope: return Info(name: "Telescope", tasks: 16, line: "On clear nights, look up.", spot: [2.3, y, 2.95], landSpot: [-9.3, 0.05], room: 0.4)
        case .statue: return Info(name: "Cat statue", tasks: 16, line: "The cat asked for this.", spot: [-2.55, y, 1.05], room: 0.35)
        case .flag: return Info(name: "Flag", tasks: 8, line: "Your colors, up high.", spot: [-2.2, y, 3.55], room: 0.2)
        case .dog: return Info(name: "Dog", tasks: 16, line: "Already loves you.", spot: [0.35, y, 1.35], room: 0.2, isPet: true)
        case .bunny: return Info(name: "Bunny", tasks: 8, line: "Will eat the veggie patch.", spot: [1.05, y, 2.55], room: 0.2, isPet: true)
        case .hen: return Info(name: "Hen", tasks: 8, line: "Runs the place.", spot: [-1.75, y, 1.0], room: 0.2, isPet: true)
        }
    }

    var name: String { info.name }

    /// Where it stands, given whether there's more land. Things that need a
    /// lot of room share one spot in front until then.
    func spot(hasLand: Bool) -> Vec3 {
        guard hasLand, let land = info.landSpot else { return info.spot }
        return [land.x, info.spot.y, land.y]
    }

    // MARK: Colors

    struct Tint: Identifiable, Hashable {
        var name: String, hex: String
        var id: String { hex }
    }

    static let colors = [
        Tint(name: "Clay", hex: "#b05b3b"), Tint(name: "Ochre", hex: "#c9893a"), Tint(name: "Sage", hex: "#5a7b6d"), Tint(name: "Dusk", hex: "#4a5a80"),
        Tint(name: "Plum", hex: "#8b6b85"), Tint(name: "Pink", hex: "#d98c86"), Tint(name: "Cream", hex: "#fbf3e4"),
    ]
    static let furs = [
        Tint(name: "Tan", hex: "#c98d62"), Tint(name: "Cream", hex: "#fbf3e4"), Tint(name: "Gray", hex: "#8d8a88"),
        Tint(name: "Brown", hex: "#7a5240"), Tint(name: "Black", hex: "#4b4643"),
    ]

    var tints: [Tint] { !info.hasColor ? [] : info.isPet ? Self.furs : Self.colors }

    /// The color it has until someone picks another.
    func usualTint(_ style: IslandStyle) -> String {
        var random = IslandRandom(style.seed &+ (Self.allCases.firstIndex(of: self) ?? 0) &* 131)
        _ = random.next()
        return random.pick(info.isPet ? Self.furs : Self.colors).hex
    }

    // MARK: Stages

    struct Stage {
        var name: String
        var items: [IslandItem]
    }

    static let stages = [
        Stage(name: "Settling in", items: [.bench, .fire, .blanket, .birdhouse, .fence, .bunny]),
        Stage(name: "Making it home", items: [.lights, .parasol, .castle, .bridge, .veg, .hen]),
        Stage(name: "Room to grow", items: [.land, .tent, .pond, .dog, .hive, .hammock]),
        Stage(name: "By the sea", items: [.dock, .raft, .surf, .flag, .tea, .statue]),
        Stage(name: "Dreaming big", items: [.windmill, .lighthouse, .balloon, .greenhouse, .well, .scope, .swing, .scarecrow]),
    ]
    /// How many from a stage open the next one.
    static let toOpen = 4

    /// The stage someone is on, given what they've built.
    static func stage(built: Set<IslandItem>) -> Int {
        stages.dropLast().firstIndex { $0.items.filter(built.contains).count < toOpen } ?? stages.count - 1
    }

    /// How many tasks it takes. More tasks a week make things take a few more
    /// each, so they still take a while. The first small one is quick.
    func tasks(perWeek: Int, isFirst: Bool) -> Int {
        if isFirst, info.tasks == 8 { return 5 }
        return max(3, Int((Float(info.tasks) * (Float(max(1, perWeek)) / 3).squareRoot()).rounded()))
    }
}
