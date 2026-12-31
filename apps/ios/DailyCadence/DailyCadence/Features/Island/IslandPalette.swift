import CoreGraphics
import Foundation
import RealityKit

/// One color on the island and how the seasons change it.
nonisolated struct IslandPaint: Hashable {
    enum Season: Hashable { case none, leaves, bush }

    var hex: String
    /// How much snow settles on it, 0 to 1.
    var snow: Float = 1
    /// Leaves turn with the seasons.
    var season: Season = .none
    /// Makes it darker or lighter, so leaves of one tree differ a little.
    var shade: Float = 1

    init(_ hex: String, snow: Float = 1, season: Season = .none, shade: Float = 1) {
        (self.hex, self.snow, self.season, self.shade) = (hex, snow, season, shade)
    }
}

/// Every color on the island in one small texture.
///
/// Each paint has a column. A corner of a mesh points at its paint's column,
/// and at a row for how far that surface faces up. Snow and autumn then only
/// repaint this texture, and one material draws nearly everything.
final class IslandPalette {
    static let columns = 1024, rows = 32

    private var paints: [IslandPaint: Int] = [:]
    private var order: [IslandPaint] = []
    private(set) var texture: TextureResource?
    private var isStale = true

    /// 0 for bare ground to 1 for snow everywhere that faces up.
    var snow: Float = 0 { didSet { if abs(snow - drawnSnow) > 0.015 || (snow != drawnSnow && (snow == 0 || snow == 1)) { isStale = true } } }
    /// What leaves turn toward, and how far.
    var leaves: (color: IslandColor, amount: Float) = (IslandColor("#74ad55"), 0) { didSet { isStale = isStale || oldValue != leaves } }
    private var drawnSnow: Float = -1

    /// The column for a paint, added the first time it's asked for.
    func column(_ paint: IslandPaint) -> Float {
        let index: Int
        if let known = paints[paint] {
            index = known
        } else {
            index = min(order.count, Self.columns - 1)
            if order.count < Self.columns { order.append(paint) }
            paints[paint] = index
            isStale = true
        }
        return (Float(index) + 0.5) / Float(Self.columns)
    }

    func color(_ paint: IslandPaint) -> IslandColor {
        var color = IslandColor(paint.hex)
        switch paint.season {
        case .none: break
        case .leaves: color = color.mixed(with: leaves.color, leaves.amount)
        case .bush: color = color.mixed(with: leaves.color, leaves.amount * 0.35)
        }
        color = color.scaled(paint.shade)
        // A little chalk in everything keeps strong light from making it loud.
        let gray = color.lightness
        return color.mixed(with: IslandColor(r: gray, g: gray, b: gray), 0.12).mixed(with: IslandColor(r: 1, g: 0.98, b: 0.94), 0.07)
    }

    /// Repaints the texture if something changed. Call once a frame.
    func update() {
        guard isStale, let image = draw() else { return }
        isStale = false
        drawnSnow = snow
        let options = TextureResource.CreateOptions(semantic: .color, mipmapsMode: .none)
        if let texture {
            try? texture.replace(withImage: image, options: options)
        } else {
            texture = try? TextureResource(image: image, options: options)
        }
    }

    private func draw() -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: Self.columns * Self.rows * 4)
        let white = IslandColor(r: 0.93, g: 0.965, b: 1)
        for (column, paint) in order.enumerated() {
            let base = color(paint)
            for row in 0..<Self.rows {
                // The top row of the image is a surface facing straight up.
                let up = 1 - (Float(row) + 0.5) / Float(Self.rows)
                let shown = base.mixed(with: white, smooth(0.28, 0.62, up) * snow * paint.snow)
                let at = (row * Self.columns + column) * 4
                pixels[at] = UInt8(clamp(shown.r) * 255)
                pixels[at + 1] = UInt8(clamp(shown.g) * 255)
                pixels[at + 2] = UInt8(clamp(shown.b) * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: Self.columns, height: Self.rows, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: Self.columns * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
