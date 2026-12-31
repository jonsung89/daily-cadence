import Foundation

/// What makes one person's island look different from the next: the wood, the
/// roof, the door, and small changes to everything they build. It comes from a
/// number that's picked once and never changes.
nonisolated struct IslandStyle: Equatable {
    let seed: Int
    /// Light, lighter, dark and darkest.
    let wood: [String]
    let trim: String
    /// Four close shades, so tiles vary.
    let roof: [String]
    let door: String

    init(seed: Int) {
        self.seed = seed
        var random = IslandRandom(seed &* 7919 &+ 13)
        for _ in 0..<5 { _ = random.next() }
        wood = random.pick(Self.woods)
        trim = random.pick(Self.trims)
        roof = random.pick(Self.roofs)
        door = random.pick(Self.doors)
    }

    /// How one built thing differs: a little bigger, turned, taller, with a
    /// slightly different color and a small extra beside it.
    struct Twist: Equatable {
        var size: Float
        var tall: Float
        var turn: Float
        var hue: Float
        var light: Float
        var extra: Int
        var side: Float
    }

    func twist(_ item: IslandItem) -> Twist {
        var random = IslandRandom(seed &* 31 &+ (IslandItem.allCases.firstIndex(of: item) ?? 0) &* 977 &+ 5)
        for _ in 0..<3 { _ = random.next() }
        return Twist(
            size: 0.94 + random.next() * 0.13, tall: 0.95 + random.next() * 0.12, turn: (random.next() - 0.5) * 0.4,
            hue: (random.next() - 0.5) * 0.05, light: 0.9 + random.next() * 0.2, extra: Int(random.next() * 5.99), side: random.next() > 0.5 ? 1 : -1
        )
    }

    /// The color someone picked, shifted a touch so two people's don't match.
    func tint(_ hex: String, _ twist: Twist) -> String {
        let c = IslandColor(hex)
        let top = max(c.r, c.g, c.b), low = min(c.r, c.g, c.b), l = (top + low) / 2, d = top - low
        guard d > 0.001 else { return c.scaled(twist.light).hex }
        let s = l > 0.5 ? d / (2 - top - low) : d / (top + low)
        var h = top == c.r ? (c.g - c.b) / d + (c.g < c.b ? 6 : 0) : top == c.g ? (c.b - c.r) / d + 2 : (c.r - c.g) / d + 4
        h = (h / 6 + twist.hue + 1).truncatingRemainder(dividingBy: 1)
        let light = clamp(l * twist.light, 0, 0.95)
        let q = light < 0.5 ? light * (1 + s) : light + s - light * s, p = 2 * light - q
        func channel(_ t: Float) -> Float {
            let t = (t + 1).truncatingRemainder(dividingBy: 1)
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            return t < 2 / 3 ? p + (q - p) * (2 / 3 - t) * 6 : p
        }
        return IslandColor(r: channel(h + 1 / 3), g: channel(h), b: channel(h - 1 / 3)).hex
    }

    private static let woods = [
        ["#b98559", "#c69468", "#8f6240", "#7a5240"], ["#8f5f40", "#a0704e", "#6e4731", "#553626"],
        ["#dccfba", "#e8dcc8", "#bfae97", "#9c8c77"], ["#a79c8d", "#b8ad9d", "#857a6c", "#6a6055"],
        ["#bb6f50", "#c98262", "#8f4a35", "#6e3829"], ["#8fb3a1", "#a5c5b5", "#6c9080", "#527163"],
    ]
    private static let trims = ["#fff6e8", "#f7d9d0", "#d9e7f1", "#f6e3ae", "#dcead2", "#e9dcf0"]
    private static let roofs = [
        ["#c4704c", "#b9623f", "#cf7d57", "#c06a47"], ["#5f7d94", "#54718a", "#6d8ca2", "#5a7890"],
        ["#7d9a72", "#718f67", "#8ba87f", "#77956d"], ["#8d6a86", "#80607a", "#9b7793", "#88657f"],
        ["#cf8a86", "#c47d79", "#da9893", "#c98480"], ["#d3ab5c", "#c79e50", "#dfb96b", "#cda456"],
    ]
    private static let doors = ["#5a7b6d", "#4a5a80", "#b05b3b", "#8b6b85", "#d9a441", "#5f9ec4"]
}
