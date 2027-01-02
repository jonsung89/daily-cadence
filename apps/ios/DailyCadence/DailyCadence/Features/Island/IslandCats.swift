import RealityKit
import simd

/// What the two kittens get up to. They mostly please themselves, and now
/// and then they want to be near each other or the little person.
@MainActor
final class IslandCats {
    enum Doing: String, CaseIterable {
        case explore, sit, wash, nap, sun, stretch, chase, chased, cuddle, rub, follow, belly, roof, pet
    }

    private unowned let world: IslandWorld
    private let cats: [IslandCat]
    private(set) var doing: [Doing] = [.sit, .nap]
    private var recent: [[Doing]] = [[], []]
    /// How long each has been at it, so nothing goes on forever.
    private var busyFor: [Float] = [0, 0]
    private var wasLying = false

    init(world: IslandWorld) {
        self.world = world
        cats = [
            IslandCat(.black, at: Self.nook + [0.62, 0.42], facing: 0.3, in: world),
            IslandCat(.tabby, at: Self.nook, facing: 0.7, in: world),
        ]
        rest()
    }

    /// A sunny spot by the house that's kept clear of flowers.
    static let nook = SIMD2<Float>(-0.15, 0.62)

    private func cat(_ kitten: IslandKitten) -> IslandCat { cats[kitten.rawValue] }
    func spot(of kitten: IslandKitten) -> Vec3 { cat(kitten).middle }

    /// One sits and one sleeps, for when things shouldn't move.
    private func rest() {
        cats[0].place(at: Self.nook + [0.5, 0.36], facing: 0.25, .sit)
        cats[1].place(at: Self.nook, facing: 0.7, .sleep)
        doing = [.sit, .nap]
    }

    // MARK: Every frame

    private var wasStill = false

    func update(_ dt: Float) {
        guard !world.isStill else {
            if !wasStill { rest() }
            wasStill = true
            return
        }
        wasStill = false
        guard let life = world.life else { return }
        let isLying = life.isLying
        if isLying, !wasLying { settleOn(life) }
        wasLying = isLying
        for (i, cat) in cats.enumerated() {
            busyFor[i] += dt
            keepUp(i, life)
            var others = [cats[1 - i].ground]
            // A cat that's saying hello wants to be close.
            if doing[i] != .rub, doing[i] != .belly { others.append(life.at) }
            if doing[i] == .cuddle || doing[1 - i] == .cuddle { others.removeFirst() }
            cat.update(dt, away: cat.isDown ? others : [])
            if cat.isIdle { decide(i, life) }
        }
    }

    /// Stops what no longer makes sense.
    private func keepUp(_ i: Int, _ life: IslandLife) {
        let cat = cats[i]
        switch doing[i] {
        case .belly where !life.isLying:
            // Whoever it was sleeping on is getting up.
            let isOn = cat.seat != nil
            begin(i, .stretch, [IslandCat.Step(moves: isOn ? [.hop(ground(beside(life, 0.55)))] : [], speed: 0.6, pose: .stretch, seconds: 1.8), IslandCat.Step(pose: .sit, seconds: 2)])
        case .rub where life.isWalking && busyFor[i] > 0.4:
            begin(i, .sit, [IslandCat.Step(pose: .sit, seconds: 1.6)])
            cat.watching = { [weak life] in life.map { $0.place + [0, 0.6, 0] } ?? .zero }
        default: break
        }
    }

    // MARK: Choosing

    private func begin(_ i: Int, _ next: Doing, _ steps: [IslandCat.Step]) {
        doing[i] = next
        recent[i] = Array(([next] + recent[i]).prefix(4))
        busyFor[i] = 0
        cats[i].perform(steps)
    }

    private func decide(_ i: Int, _ life: IslandLife) {
        let sky = world.scene.sky, isWet = sky.weather == .rain || sky.weather == .snow, other = cats[1 - i]
        var ideas: [(Doing, Float)] = [(.sit, 1.2), (.wash, 1.2), (.nap, sky.isDark || isWet ? 3 : 1), (.stretch, 0.6)]
        if sky.weather != .rain {
            ideas += [(.explore, 2.2), (.roof, 0.9)]
            if isFree(1 - i) { ideas.append((.chase, 2)) }
        }
        if sky.weather == .sunny, !sky.isDark { ideas.append((.sun, 2)) }
        if isFree(1 - i), other.isDown { ideas.append((.cuddle, sky.isDark || isWet ? 2 : 0.9)) }
        if life.isStandingAround, Self.isDry(life.at) { ideas.append((.rub, 4)) } else if life.isWalking, sky.weather != .rain { ideas.append((.follow, 1)) }
        let fresh = ideas.filter { !recent[i].contains($0.0) }, from = fresh.isEmpty ? ideas : fresh
        var pick = Float.random(in: 0..<from.reduce(0) { $0 + $1.1 })
        let next = from.first { pick -= $0.1; return pick < 0 }?.0 ?? .sit
        start(next, i, life)
    }

    /// Whether the other one would drop what it's doing to play.
    private func isFree(_ i: Int) -> Bool { [.sit, .wash, .explore, .stretch, .nap, .sun].contains(doing[i]) && cats[i].isDown }

    /// Starts something now. Also used to look at one thing at a time.
    func start(_ next: Doing, for kitten: IslandKitten) {
        guard let life = world.life else { return }
        start(next, kitten.rawValue, life)
    }

    private func start(_ next: Doing, _ i: Int, _ life: IslandLife) {
        typealias Step = IslandCat.Step
        let cat = cats[i], front = Float.random(in: -0.5...0.7)
        switch next {
        case .explore:
            let first = Self.haunts.randomElement() ?? "mid", second = Self.haunts.randomElement() ?? "front"
            begin(i, next, [
                Step(moves: walk(cat.ground, to: first, spread: 0.3), speed: .random(in: 0.5...0.8), pose: .stand, seconds: 1.6),
                Step(moves: walk(IslandLife.named(first), to: second, spread: 0.3), speed: 0.55, pose: .sit, seconds: 2.5, face: front),
            ])
        case .sit: begin(i, next, [Step(moves: walk(cat.ground, to: nearest(cat.ground), spread: 0.35), pose: .sit, seconds: .random(in: 4...7), face: front)])
        case .wash: begin(i, next, [Step(pose: .sit, seconds: 0.8), Step(pose: .wash, seconds: .random(in: 5...8)), Step(pose: .sit, seconds: 1.2)])
        case .stretch: begin(i, next, [Step(pose: .stretch, seconds: 2.2), Step(pose: .stand, seconds: 0.8)])
        case .nap:
            let bed = Self.beds.min { simd_distance($0, cats[1 - i].ground) > simd_distance($1, cats[1 - i].ground) } ?? Self.nook
            begin(i, next, [Step(moves: walk(cat.ground, to: bed), pose: .loaf, seconds: 2, face: front), Step(pose: .sleep, seconds: .random(in: 10...18)), Step(pose: .stretch, seconds: 2.2)])
        case .sun:
            let warm = ["front", "yard", "sand"].map(IslandLife.named).filter { simd_distance($0, life.at) > 0.9 }.randomElement() ?? Self.nook
            begin(i, next, [
                Step(moves: walk(cat.ground, to: warm + [0.38, 0.18]), pose: .sit, seconds: 1),
                Step(pose: .flop, seconds: .random(in: 9...15), face: .pi / 2 + 0.3),
                Step(pose: .stretch, seconds: 2.2),
            ])
        case .chase, .chased: chase(next == .chase ? i : 1 - i)
        case .cuddle: cuddle()
        case .rub: sayHello(i, life)
        case .follow:
            // As far as the beach, if they're going for a swim.
            var end = (life.goal ?? life.at) + [0.4, 0.25]
            if !Self.isDry(end) { end = IslandLife.named("sand") }
            if !world.keepsakes.roomForCat(end) { end = IslandLife.named(end.x > 4.35 ? "bank" : "mid") }
            begin(i, next, [Step(moves: walk(cat.ground, to: end), speed: 0.85, pose: .sit, seconds: 3, isHappy: true)])
        case .belly: nap(i, on: life)
        case .roof: climb(i)
        case .pet: wait(i)
        }
    }

    // MARK: Together

    private func chase(_ i: Int) {
        typealias Step = IslandCat.Step
        let hunter = cats[i], runner = cats[1 - i], laps = [["mid", "front", "shore", "front", "mid", "path"], ["path", "mid", "yard", "front", "tree", "front", "yard"], ["yard", "shore", "sand", "shore", "front", "mid"]]
        let names = laps.randomElement() ?? laps[0]
        let start = nearest(runner.ground), lap = walk(runner.ground, to: names[0]) + zip(names, names.dropFirst()).flatMap { walk(IslandLife.named($0), to: $1) }
        let end = IslandLife.named(names.last ?? start)
        // It creeps up, wiggles and goes. The other one has seen it coming.
        begin(i, .chase, [
            Step(moves: walk(hunter.ground, to: near(runner.ground, from: hunter.ground, 0.75)), speed: 0.7, pose: .wiggle, seconds: 1.3, face: nil, onDone: { [weak self] in
                guard let self, doing[1 - i] == .chased else { return }
                begin(1 - i, .chased, [
                    Step(moves: lap, speed: 1.75, pose: .flop, seconds: 3.6),
                    Step(pose: .sit, seconds: 2),
                ])
            }),
            Step(moves: [.walk(runner.ground)] + lap.dropLast(), speed: 1.75, pose: .wiggle, seconds: 0.5),
            Step(moves: [.hop(ground(end + [0.36, 0.16]))], pose: .flop, seconds: 2.6, face: 0.4),
            Step(pose: .sit, seconds: 2),
        ])
        begin(1 - i, .chased, [Step(pose: .sit, seconds: 14)])
        runner.watching = { [weak hunter] in hunter?.middle ?? .zero }
    }

    /// Side by side, one curled against the other.
    private func cuddle() {
        typealias Step = IslandCat.Step
        let long = Float.random(in: 14...22)
        for (i, side) in ([-0.105, 0.105] as [Float]).enumerated() {
            begin(i, .cuddle, [
                Step(moves: walk(cats[i].ground, to: Self.nook + [side, 0]), pose: .loaf, seconds: 1.2, face: 0.35 - side * 2.4),
                Step(pose: .loaf, seconds: 1.5, face: 0.35 - side * 2.4),
                Step(pose: .sleep, seconds: long, face: 0.35 - side * 2.4),
                Step(pose: .stretch, seconds: 2),
            ])
        }
    }

    // MARK: With the little person

    /// Around their legs, tail up, leaning in.
    private func sayHello(_ i: Int, _ life: IslandLife) {
        typealias Step = IslandCat.Step
        let cat = cats[i], to = life.at, off = cat.ground - to, from = atan2(off.x, off.y), way: Float = Bool.random() ? 1 : -1
        let circle: [IslandCat.Move] = (0...22).map { n in
            let a = from + way * Float(n) * 0.42, r: Float = 0.235 + 0.03 * sin(Float(n) * 1.3)
            return .walk([to.x + sin(a) * r, to.y + cos(a) * r * 0.95])
        }
        let last = from + way * 22 * 0.42
        begin(i, .rub, [
            Step(moves: walk(cat.ground, to: to + SIMD2(sin(from), cos(from)) * 0.3), speed: 0.9, pose: .stand, seconds: 0.1, isHappy: true),
            Step(moves: circle, speed: 0.42, pose: .sit, seconds: 3, face: last + .pi, isHappy: true, onArrive: { [weak cat, weak life] in
                cat?.watching = { life.map { $0.place + [0, 0.6, 0] } ?? .zero }
            }),
        ])
    }

    /// Someone has just lain down.
    private func settleOn(_ life: IslandLife) {
        let near = cats.indices.filter { cats[$0].isDown }.sorted { simd_distance(cats[$0].ground, life.at) < simd_distance(cats[$1].ground, life.at) }
        guard let first = near.first else { return }
        nap(first, on: life)
    }

    private func nap(_ i: Int, on life: IslandLife) {
        typealias Step = IslandCat.Step
        let cat = cats[i], side = beside(life, 0.42), facing = life.facing + .pi
        if [.chase, .chased, .cuddle].contains(doing[1 - i]) { begin(1 - i, .sit, [Step(pose: .sit, seconds: 2)]) }
        begin(i, .belly, [
            Step(moves: walk(cat.ground, to: side), speed: 1.5, pose: .stand, seconds: 0.4, face: life.facing - .pi / 2),
            Step(moves: [.hop(life.belly)], pose: .stand, seconds: 0.7, face: facing, onArrive: { [weak cat, weak life] in cat?.seat = { life?.belly ?? .zero } }),
            Step(pose: .loaf, seconds: 1.6, face: facing),
            Step(pose: .sleep, seconds: 60, face: facing),
        ])
    }

    private func beside(_ life: IslandLife, _ far: Float) -> SIMD2<Float> {
        // They lie with their head behind where they stand.
        life.ahead(-0.32, -far)
    }

    /// The kitten to go and pet, and where to stand. It waits there.
    func callForPetting() -> (stand: SIMD2<Float>, near: String, face: Float, done: () -> Void)? {
        guard let i = cats.indices.shuffled().first(where: { isFree($0) && !cats[$0].isMoving }) else { return nil }
        let at = cats[i].ground, place = nearest(at), from = IslandLife.named(place), stand = near(at, from: simd_distance(at, from) > 0.35 ? from : at + [0.1, 0.4], 0.36)
        wait(i)
        return (stand, place, atan2(at.x - stand.x, at.y - stand.y), { [weak self] in
            guard let self, doing[i] == .pet else { return }
            begin(i, .stretch, [IslandCat.Step(pose: .stretch, seconds: 2)])
        })
    }

    private func wait(_ i: Int) {
        begin(i, .pet, [IslandCat.Step(pose: .sit, seconds: 16)])
        cats[i].watching = { [weak self] in self?.world.life.map { $0.place + [0, 0.6, 0] } ?? .zero }
    }

    // MARK: The roof

    private func climb(_ i: Int) {
        typealias Step = IslandCat.Step
        let cat = cats[i], start = IslandHome.jumpFrom, from = ground(start)
        let edge = IslandHome.onRoof(1.08, 0.62), top = IslandHome.onRoof(0, 0.72), back = IslandHome.onRoof(0, -0.3), front = IslandHome.facing
        let away = walk(cat.ground, to: "mid") + [.walk([-0.28, 1.0]), .walk([0.24, 0.2]), .walk(start)]
        begin(i, .roof, [
            Step(moves: away, speed: 0.75, pose: .wiggle, seconds: 1.2, face: front - .pi / 2),
            Step(moves: [.hop(edge), .climb(top)], speed: 0.6, pose: .sit, seconds: 5, face: front),
            Step(moves: [.climb(back), .climb(IslandHome.onRoof(0, 0.3))], speed: 0.42, pose: .loaf, seconds: 3, face: front + 0.5),
            Step(pose: .sleep, seconds: .random(in: 7...12), face: front + 0.5),
            Step(pose: .stretch, seconds: 2, face: front),
            Step(moves: [.climb(edge), .hop(from), .walk([0.24, 0.2])], speed: 0.6, pose: .sit, seconds: 1.5),
        ])
    }

    // MARK: Getting around

    private static let haunts = ["yard", "camp", "door", "path", "mid", "front", "shore", "west", "tree", "sand"]
    private static let beds = [nook, IslandLife.named("door") + [0.3, 0.1], IslandLife.named("front") + [-0.3, 0.3], IslandLife.named("west") + [0.2, 0.2]]

    /// Cats don't like the sea.
    private static func isDry(_ spot: SIMD2<Float>) -> Bool { IslandLife.height(spot.x, spot.y) > 0.08 }

    private func ground(_ spot: SIMD2<Float>) -> Vec3 { [spot.x, IslandLife.height(spot.x, spot.y), spot.y] }
    private func nearest(_ spot: SIMD2<Float>) -> String { IslandLife.nearest(spot) }

    /// A spot this far from `to`, on the side of `from`.
    private func near(_ to: SIMD2<Float>, from: SIMD2<Float>, _ far: Float) -> SIMD2<Float> {
        let off = from - to, long = simd_length(off)
        return long <= far ? from : to + off / long * far
    }

    private func walk(_ from: SIMD2<Float>, to place: String, spread: Float = 0) -> [IslandCat.Move] {
        var way = IslandLife.way(from: from, to: place)
        if spread > 0, let last = way.popLast() {
            let end = last + SIMD2<Float>(.random(in: -spread...spread), .random(in: -spread...spread) * 0.7)
            way.append(world.keepsakes.roomForCat(end) ? end : last)
        }
        return way.map { .walk($0) }
    }

    /// Along the paths, or straight over when it's close.
    private func walk(_ from: SIMD2<Float>, to spot: SIMD2<Float>) -> [IslandCat.Move] {
        simd_distance(from, spot) < 1.1 ? [.walk(spot)] : walk(from, to: nearest(spot)) + [.walk(spot)]
    }
}
