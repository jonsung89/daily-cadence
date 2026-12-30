import Foundation
import simd

typealias Vec3 = SIMD3<Float>

/// Small helpers the island's code shares. Nothing here belongs to an actor,
/// so meshes can be made off the main thread.
nonisolated func clamp(_ x: Float, _ low: Float = 0, _ high: Float = 1) -> Float { min(high, max(low, x)) }

/// 0 before `from`, 1 after `to`, eased in between.
nonisolated func smooth(_ from: Float, _ to: Float, _ x: Float) -> Float {
    let t = clamp((x - from) / (to - from))
    return t * t * (3 - 2 * t)
}

nonisolated func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
nonisolated func mix(_ a: Vec3, _ b: Vec3, _ t: Float) -> Vec3 { a + (b - a) * t }

/// Grows past full size and settles, for things that appear.
nonisolated func popped(_ t: Float) -> Float {
    let t = clamp(t)
    return max(0.001, t * (1 + 0.45 * sin(t * .pi)))
}

nonisolated func hypot2(_ x: Float, _ z: Float) -> Float { (x * x + z * z).squareRoot() }

/// Rotation around x, then y, then z of the turned axes.
nonisolated func euler(_ x: Float, _ y: Float, _ z: Float) -> simd_quatf {
    simd_quatf(angle: x, axis: [1, 0, 0]) * simd_quatf(angle: y, axis: [0, 1, 0]) * simd_quatf(angle: z, axis: [0, 0, 1])
}

/// The same numbers every time for the same seed, so an island looks the same
/// each time it's opened.
nonisolated struct IslandRandom {
    private var state: UInt64

    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next() -> Float {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Float(state >> 40) / Float(1 << 24)
    }

    mutating func next(_ range: ClosedRange<Float>) -> Float { range.lowerBound + next() * (range.upperBound - range.lowerBound) }

    mutating func pick<T>(_ list: [T]) -> T { list[min(list.count - 1, Int(next() * Float(list.count)))] }
}

/// A color as 0 to 1 sRGB values.
nonisolated struct IslandColor: Hashable {
    var r: Float, g: Float, b: Float

    init(r: Float, g: Float, b: Float) { (self.r, self.g, self.b) = (r, g, b) }

    /// "#c8553d".
    init(_ hex: String) {
        let value = UInt32(hex.drop { $0 == "#" }, radix: 16) ?? 0xFFFFFF
        self.init(r: Float(value >> 16 & 255) / 255, g: Float(value >> 8 & 255) / 255, b: Float(value & 255) / 255)
    }

    func mixed(with other: IslandColor, _ t: Float) -> IslandColor {
        IslandColor(r: mix(r, other.r, t), g: mix(g, other.g, t), b: mix(b, other.b, t))
    }

    func scaled(_ k: Float) -> IslandColor { IslandColor(r: clamp(r * k), g: clamp(g * k), b: clamp(b * k)) }

    var hex: String { String(format: "#%02x%02x%02x", Int(clamp(r) * 255 + 0.5), Int(clamp(g) * 255 + 0.5), Int(clamp(b) * 255 + 0.5)) }
    /// How light it is, 0 to 1.
    var lightness: Float { (max(r, g, b) + min(r, g, b)) / 2 }
}
