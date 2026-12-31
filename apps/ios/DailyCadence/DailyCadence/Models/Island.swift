import Foundation

/// One year's island, as it's saved. It only holds what can't be worked out:
/// trees and flowers follow from the days goals were done.
struct Island: Codable, Hashable, Identifiable {
    /// The year it's for. One begun in December is for the next year.
    let year: Int
    /// Days from here on count. Always the first of a month.
    private(set) var start: CalendarDay
    var name: String
    /// Makes everyone's things a little different.
    var seed: Int
    var look = IslandLook()
    /// Whether they've made their little person yet.
    var hasLook = false
    var built: [Built] = []
    var build: Build?
    var plots: [Plot] = []
    /// Which plot each finished task belongs to, oldest first.
    var order: [Int] = []
    /// Finished tasks that have already been watered on screen.
    var seen = 0
    /// Set when they moved on to the next year. It stays as it was then.
    var isFinished = false

    var id: Int { year }

    struct Built: Codable, Hashable {
        var item: IslandItem
        var tint: String
    }

    struct Build: Codable, Hashable {
        var item: IslandItem
        var tint: String
        var needed: Int
        /// How many tasks were done when it was picked.
        var from: Int
    }

    /// A goal's place: one tree, and flowers around it.
    struct Plot: Codable, Hashable {
        var goalId: UUID
        var flower: String
        var fruit: String
        var tasks = 0
    }

    init(year: Int, start: CalendarDay, name: String, seed: Int) {
        (self.year, self.start, self.name, self.seed) = (year, start, name, seed)
    }

    // MARK: Reading older or newer versions

    private enum CodingKeys: String, CodingKey { case year, start, name, seed, look, hasLook, built, build, plots, order, seen, isFinished }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        year = try box.decode(Int.self, forKey: .year)
        start = try box.decode(CalendarDay.self, forKey: .start)
        name = try box.decode(String.self, forKey: .name)
        seed = try box.decode(Int.self, forKey: .seed)
        look = (try? box.decode(IslandLook.self, forKey: .look)) ?? IslandLook()
        hasLook = (try? box.decode(Bool.self, forKey: .hasLook)) ?? false
        // Something this version doesn't know is left out, not an error.
        built = ((try? box.decode([Maybe<Built>].self, forKey: .built)) ?? []).compactMap(\.value)
        build = try? box.decodeIfPresent(Build.self, forKey: .build)
        plots = (try? box.decode([Plot].self, forKey: .plots)) ?? []
        order = ((try? box.decode([Int].self, forKey: .order)) ?? []).filter { plots.indices.contains($0) }
        for i in plots.indices { plots[i].tasks = order.count { $0 == i } }
        seen = min((try? box.decode(Int.self, forKey: .seen)) ?? 0, order.count)
        isFinished = (try? box.decode(Bool.self, forKey: .isFinished)) ?? false
    }

    private struct Maybe<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    // MARK: Progress

    var tasks: Int { order.count }

    /// Tasks done on what's being built.
    var progress: Int { build.map { min($0.needed, max(0, tasks - $0.from)) } ?? 0 }

    func has(_ item: IslandItem) -> Bool { built.contains { $0.item == item } }
    var builtItems: Set<IslandItem> { Set(built.map(\.item)) }

    /// How many tasks an item would take now, at this many days a week.
    func needed(_ item: IslandItem, perWeek: Int) -> Int { item.tasks(perWeek: perWeek, isFirst: built.isEmpty) }

    /// Starts building something. Changing what's being built keeps the
    /// tasks already done on it.
    mutating func pick(_ item: IslandItem, tint: String, perWeek: Int) {
        guard !has(item) else { return }
        if build?.item == item {
            build?.tint = tint
            return
        }
        let needed = needed(item, perWeek: perWeek), kept = min(progress, needed - 1)
        build = Build(item: item, tint: tint, needed: needed, from: tasks - kept)
    }

    mutating func paint(_ item: IslandItem, _ tint: String) {
        for i in built.indices where built[i].item == item { built[i].tint = tint }
        if build?.item == item { build?.tint = tint }
    }

    /// Matches trees and flowers to how often each goal has been done, and
    /// finishes what's being built if that was the last task.
    ///
    /// - Parameters:
    ///   - counts: Days done per goal since `start`.
    ///   - goals: The goals there are, oldest first. One that was deleted
    ///     keeps its tree and flowers, and gets them if it was done.
    ///   - earlier: Last year's plots, for how a deleted goal looked.
    mutating func update(counts: [UUID: Int], goals: [Goal], earlier: [Plot] = []) {
        guard !isFinished else { return }
        func add(_ goalId: UUID, _ usual: (String, String)) {
            guard !plots.contains(where: { $0.goalId == goalId }) else { return }
            let used = Set(plots.map(\.flower))
            let flower = used.contains(usual.0) ? Self.spare.first { !used.contains($0) } ?? usual.0 : usual.0
            plots.append(Plot(goalId: goalId, flower: flower, fruit: usual.1))
        }
        let usual = ("#f2c64b", "#e8b04a"), known = Set(goals.map(\.id))
        for goal in goals { add(goal.id, Self.colors[goal.color] ?? usual) }
        // The same order on every iPhone.
        let gone = counts.filter { $0.value > 0 && !known.contains($0.key) }.keys.sorted { $0.uuidString < $1.uuidString }
        for goalId in gone { add(goalId, earlier.first { $0.goalId == goalId }.map { ($0.flower, $0.fruit) } ?? usual) }
        for i in plots.indices {
            let count = counts[plots[i].goalId] ?? 0
            while plots[i].tasks < count {
                plots[i].tasks += 1
                order.append(i)
            }
            // A deleted goal nothing is known about keeps what it has.
            guard known.contains(plots[i].goalId) || counts[plots[i].goalId] != nil else { continue }
            while plots[i].tasks > count, let last = order.lastIndex(of: i) {
                plots[i].tasks -= 1
                order.remove(at: last)
            }
        }
        seen = min(seen, order.count)
        if let build, tasks - build.from >= build.needed {
            built.append(Built(item: build.item, tint: build.tint))
            self.build = nil
        }
    }

    /// Takes back the spot of a goal that wasn't done here.
    mutating func removeEmptyPlot(of goalId: UUID) {
        guard !isFinished, let index = plots.firstIndex(where: { $0.goalId == goalId && $0.tasks == 0 }) else { return }
        plots.remove(at: index)
        order = order.map { $0 > index ? $0 - 1 : $0 }
    }

    /// Joins this with a copy from another iPhone. Nothing built is lost, and
    /// where only one can win, this one does.
    func joined(with other: Island) -> Island {
        var result = self
        for thing in other.built where !result.has(thing.item) { result.built.append(thing) }
        if result.build == nil { result.build = other.build }
        result.start = min(start, other.start)
        if let build = result.build, result.has(build.item) { result.build = nil }
        if !hasLook, other.hasLook { (result.look, result.hasLook, result.name) = (other.look, true, other.name) }
        // A finished year has its final count. A copy that wasn't finished may
        // still have tasks that belong to the next one.
        let takesOther = isFinished == other.isFinished ? other.order.count > order.count : other.isFinished
        if takesOther { (result.plots, result.order) = (other.plots, other.order) }
        result.seen = min(max(seen, other.seen), result.order.count)
        result.isFinished = isFinished || other.isFinished
        return result
    }

    private static let colors: [GoalColor: (String, String)] = [
        .clay: ("#e07a45", "#e07a45"), .ochre: ("#f2c64b", "#e8b04a"), .moss: ("#fff4ec", "#d9553f"), .sage: ("#f7b9a0", "#e58f70"),
        .teal: ("#8cc0d6", "#8b6b85"), .dusk: ("#7f95d6", "#6f86c9"), .plum: ("#a98bc4", "#a98bc4"), .rose: ("#e58fa0", "#e58fa0"),
    ]
    private static let spare = ["#fff4ec", "#8cc0d6", "#f7b9a0", "#d9553f", "#a98bc4", "#f2c64b", "#e58fa0", "#7f95d6", "#e07a45"]

    // MARK: Drawing

    /// What the island looks like, without the sky.
    var scene: IslandScene {
        var scene = IslandScene()
        scene.style = IslandStyle(seed: seed)
        scene.plots = plots.map { .init(tasks: $0.tasks, flower: $0.flower, fruit: $0.fruit) }
        scene.order = order
        scene.built = built.map { .init(item: $0.item, tint: $0.tint) }
        scene.build = build.map { .init(item: $0.item, tint: $0.tint, done: progress, needed: $0.needed) }
        scene.look = look
        return scene
    }

    /// The island as it was before the tasks that haven't been watered yet.
    var sceneBeforeNew: IslandScene {
        var scene = scene
        scene.order = Array(order.prefix(seen))
        for i in scene.plots.indices { scene.plots[i].tasks = scene.order.count { $0 == i } }
        scene.build?.done = max(0, progress - (tasks - seen))
        return scene
    }

    /// Goals whose trees haven't had their water yet, by plot.
    var thirsty: [Int] {
        order.suffix(tasks - seen).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    var treeCount: Int { plots.count { $0.tasks > 0 } + min(IslandGarden.grove.count, plots.reduce(0) { $0 + $1.tasks / IslandGarden.tasksPerTree }) }

    /// Which year an island begun today is for, and when it starts counting.
    static func start(on day: CalendarDay) -> (year: Int, start: CalendarDay) {
        (day.month == 12 ? day.year + 1 : day.year, day.monthStart)
    }

    /// Everyone's things look a little different, and the same on every
    /// iPhone they sign in to.
    static func seed(for userId: UUID, year: Int) -> Int {
        let bytes = withUnsafeBytes(of: userId.uuid) { Array($0) }
        return bytes.reduce(year) { ($0 &* 31 &+ Int($1)) & 0xFFFFFF }
    }

    static let maxNameLength = 24
    static let names = ["Marigold", "Clover", "Juniper", "Honeycomb", "Driftwood", "Saltgrass", "Peach", "Lantern", "Willow", "Pebble", "Thistle", "Sundown"]
}
