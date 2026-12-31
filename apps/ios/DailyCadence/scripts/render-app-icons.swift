#!/usr/bin/env swift

// Renders every app icon: the main one (light and dark) and the colors and
// designs people can pick in Settings > App icon.
//
// Usage, from apps/ios/DailyCadence:
//   swift scripts/render-app-icons.swift
//
// Re-runnable; deterministic. The plant is `PlantSprout` in
// `JournalShapes.swift`, and the colors match `AppIconChoice`. Change
// them together, then run this again.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int) -> CGColor {
    CGColor(colorSpace: sRGB, components: [
        CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, 1,
    ])!
}

struct Look {
    let top, bottom, line: CGColor
    static let dark = Look(top: color(0x24332D), bottom: color(0x141C19), line: color(0xA9CBBB))

    init(top: CGColor, bottom: CGColor, line: CGColor) {
        (self.top, self.bottom, self.line) = (top, bottom, line)
    }

    /// Lighter at the top and deeper at the bottom, by the same steps for
    /// every color. `AppIconChoice.tileTop` and `tileBottom` do the same.
    init(tile: Int, line: Int = 0xF8F3E8) {
        self.init(top: color(tile + 0x111412), bottom: color(tile - 0x0B0C0B), line: color(line))
    }
}

/// `PlantSprout.path(in:)`, point for point.
func plant(in rect: CGRect) -> CGPath {
    let plantPath = CGMutablePath()

    // Stem: bottom-center curve up to a point near the top, with a
    // rightward control bias that gives the sprout its hand-drawn lean.
    let stemBottom = CGPoint(x: rect.midX, y: rect.maxY)
    let stemTop = CGPoint(x: rect.midX + rect.width * 0.06, y: rect.minY + rect.height * 0.12)
    let stemCtrl = CGPoint(x: rect.midX + rect.width * 0.20, y: rect.midY)
    plantPath.move(to: stemBottom)
    plantPath.addQuadCurve(to: stemTop, control: stemCtrl)

    // Leaf 1 — lower-left teardrop. `addLeaf` in PlantSprout draws an
    // outer arc (base→tip via outerCtrl) and an inner arc (tip→base via
    // innerCtrl), forming a closed leaf shape.
    do {
        let base = CGPoint(x: rect.midX, y: rect.maxY * 0.62)
        let tip = CGPoint(x: rect.midX - rect.width * 0.34, y: rect.maxY * 0.48)
        let outerCtrl = CGPoint(x: rect.midX - rect.width * 0.20, y: rect.maxY * 0.42)
        let innerCtrl = CGPoint(x: rect.midX - rect.width * 0.10, y: rect.maxY * 0.62)
        plantPath.move(to: base)
        plantPath.addQuadCurve(to: tip, control: outerCtrl)
        plantPath.addQuadCurve(to: base, control: innerCtrl)
    }

    // Leaf 2 — upper-right teardrop, mirror of leaf 1 above the stem.
    do {
        let base = CGPoint(x: rect.midX + rect.width * 0.05, y: rect.maxY * 0.36)
        let tip = CGPoint(x: rect.midX + rect.width * 0.32, y: rect.maxY * 0.22)
        let outerCtrl = CGPoint(x: rect.midX + rect.width * 0.24, y: rect.maxY * 0.18)
        let innerCtrl = CGPoint(x: rect.midX + rect.width * 0.16, y: rect.maxY * 0.36)
        plantPath.move(to: base)
        plantPath.addQuadCurve(to: tip, control: outerCtrl)
        plantPath.addQuadCurve(to: base, control: innerCtrl)
    }
    return plantPath
}

/// Manrope's opening quote mark, centered on its ink.
func quote(side: CGFloat) -> CGPath {
    let file = URL(fileURLWithPath: "DailyCadence/Resources/Fonts/Manrope.ttf") as CFURL
    let base = (CTFontManagerCreateFontDescriptorsFromURL(file) as! [CTFontDescriptor])[0]
    let weight = [kCTFontVariationAttribute: [0x77676874: 800]] as CFDictionary // 'wght'
    let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(base, weight), side * 1.03, nil)
    var letter: UniChar = 0x201C, glyph = CGGlyph()
    CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1)
    let path = CTFontCreatePathForGlyph(font, glyph, nil)!, ink = path.boundingBoxOfPath
    var place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: side / 2 - ink.midX, ty: side / 2 + ink.midY)
    return path.copy(using: &place)!
}

enum Design { case plant, quote }

func render(_ design: Design, _ look: Look, size: Int, to path: String) {
    let side = CGFloat(size)
    // No alpha channel: the App Store refuses a main icon that has one.
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    // Top-down, like SwiftUI, so the path's math matches.
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)

    let gradient = CGGradient(colorsSpace: sRGB, colors: [look.top, look.bottom] as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])

    switch design {
    case .plant:
        let frame = CGSize(width: side * 0.458, height: side * 0.625)
        context.translateBy(x: (side - frame.width) / 2, y: (side - frame.height) / 2)
        context.addPath(plant(in: CGRect(origin: .zero, size: frame)))
        context.setStrokeColor(look.line)
        context.setLineWidth(side * 0.019)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    case .quote:
        context.addPath(quote(side: side))
        context.setFillColor(look.line)
        context.fillPath()
    }

    let url = URL(fileURLWithPath: path) as CFURL
    guard let image = context.makeImage(),
          let file = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Couldn't write \(path)")
    }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("Couldn't write \(path)") }
    print("Wrote \(path)")
}

let sage = Look(tile: 0x5A7B6D)
let main = "DailyCadence/Assets.xcassets/AppIcon.appiconset"
render(.plant, sage, size: 1024, to: "\(main)/AppIcon-1024.png")
render(.plant, .dark, size: 1024, to: "\(main)/AppIcon-1024-dark.png")

let choices: [(plant: String, quote: String, look: Look)] = [
    ("PlantSage", "QuoteSage", sage),
    ("PlantBlush", "BlushPink", Look(tile: 0xE89BB1, line: 0xFAFAFA)),
    ("PlantCoral", "Coral", Look(tile: 0xD67B6F)),
    ("PlantMulberry", "Mulberry", Look(tile: 0x7D3F4D)),
    ("PlantTaupe", "Taupe", Look(tile: 0x9E9289, line: 0x2C2620)),
    ("PlantLavender", "Lavender", Look(tile: 0x9C8AC0)),
    ("PlantStorm", "Storm", Look(tile: 0x6D8AA1)),
    ("PlantTeal", "Teal", Look(tile: 0x3F7A7C)),
]
for choice in choices {
    for (suffix, size) in [("@2x", 120), ("@3x", 180), ("~ipad", 76), ("~ipad@2x", 152)] {
        render(.plant, choice.look, size: size, to: "DailyCadence/\(choice.plant)\(suffix).png")
        render(.quote, choice.look, size: size, to: "DailyCadence/\(choice.quote)\(suffix).png")
    }
}
