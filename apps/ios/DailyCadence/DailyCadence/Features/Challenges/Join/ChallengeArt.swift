import SwiftUI

enum ChallengeArt: CaseIterable {
    case mat, drink, book, trainers, candle, sunrise, notebook, tulips, salad

    static let cover: [Self] = [.mat, .drink, .book, .trainers]

    static func header(for presetId: String) -> [Self] {
        switch presetId {
        case "75": [.trainers, .drink, .sunrise, .book, .mat, .salad]
        case "alcohol-free": [.drink, .candle, .salad]
        case "no-spend": [.notebook, .tulips, .candle]
        case "walk": [.sunrise, .trainers, .drink]
        default: [.mat, .drink, .book]
        }
    }
}

/// Small illustrations for the catalog and the join page.
struct ChallengeArtView: View {
    let art: ChallengeArt
    let color: ChallengeColor

    var body: some View {
        Canvas { context, size in
            let short = min(size.width, size.height)
            guard short > 0 else { return }
            let scale = short / 100
            let side = scale * 100
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(background))
            var drawing = context
            drawing.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            drawing.scaleBy(x: scale, y: scale)
            let artboard = Artboard(context: drawing, color: color)
            switch art {
            case .mat: artboard.mat()
            case .drink: artboard.drink()
            case .book: artboard.book()
            case .trainers: artboard.trainers()
            case .candle: artboard.candle()
            case .sunrise: artboard.sunrise()
            case .notebook: artboard.notebook()
            case .tulips: artboard.tulips()
            case .salad: artboard.salad()
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var background: Color {
        switch art {
        case .mat, .candle, .salad: color.card.mix(with: Color(hex: 0xD8B5A1), by: 0.34)
        case .trainers: color.card.mix(with: Color(hex: 0xB5AA8F), by: 0.38)
        case .tulips: color.tint
        case .drink, .book, .sunrise, .notebook: color.top
        }
    }

    /// All coordinates are on a 100-point square.
    private struct Artboard {
        let context: GraphicsContext
        let color: ChallengeColor

        private let cream = Color(hex: 0xFFFAF4)
        private let green = Color(hex: 0x8EAD72)
        private var wash: Color { color.swatch.mix(with: color.tint, by: 0.35) }
        private var shade: Color { color.swatch.mix(with: color.accent, by: 0.44) }

        func mat() {
            floor(at: 57, fill: color.tint)
            rect(62, 9, 24, 32, radius: 1, fill: cream)
            line([point(74, 10), point(74, 40)], color.tint, width: 1.6)
            line([point(63, 25), point(85, 25)], color.tint, width: 1.6)

            // A dumbbell resting on the floor behind the mat.
            rect(17, 63, 30, 3, radius: 1.5, fill: color.accent)
            rect(15, 59, 4, 11, radius: 1.5, fill: color.accent)
            rect(20, 56, 5, 17, radius: 2, fill: shade)
            rect(39, 56, 5, 17, radius: 2, fill: shade)
            rect(45, 59, 4, 11, radius: 1.5, fill: color.accent)

            // The mat, unrolled most of the way.
            rect(9, 80, 72, 8, radius: 4, fill: wash)
            oval(68, 66, 22, 22, fill: shade)
            oval(73.5, 71.5, 11, 11, fill: wash)
            oval(77, 75, 4, 4, fill: shade)
        }

        func drink() {
            floor(at: 74, fill: wash)
            polygon([point(32, 25), point(68, 25), point(62, 83), point(38, 83)], cream)
            polygon([point(35, 40), point(65, 40), point(61, 81), point(39, 81)], green)
            fill(Color(hex: 0xE8EACD)) { p in
                p.move(to: point(35, 40))
                p.addLine(to: point(65, 40))
                p.addLine(to: point(64, 51))
                p.addQuadCurve(to: point(36, 54), control: point(55, 58))
                p.closeSubpath()
            }
            line([point(53, 12), point(48, 56)], color.accent, width: 3.5)
        }

        func book() {
            for right in [false, true] {
                func bookPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint { point(right ? 100 - x : x, y) }
                fill(cream) { p in
                    p.move(to: bookPoint(50, 29))
                    p.addQuadCurve(to: bookPoint(10, 26), control: bookPoint(32, 18))
                    p.addLine(to: bookPoint(10, 74))
                    p.addQuadCurve(to: bookPoint(50, 78), control: bookPoint(32, 67))
                    p.closeSubpath()
                }
                for y: CGFloat in [37, 47, 57] {
                    stroke(shade, width: 1.8) { p in
                        p.move(to: bookPoint(18, y))
                        p.addQuadCurve(to: bookPoint(42, y + 2), control: bookPoint(30, y - 3))
                    }
                }
            }
            line([point(50, 30), point(50, 77)], wash, width: 1.5)
        }

        func trainers() {
            floor(at: 73, fill: color.tint)
            fill(cream) { p in
                p.move(to: point(14, 46))
                p.addQuadCurve(to: point(34, 41), control: point(29, 53))
                p.addQuadCurve(to: point(84, 64), control: point(55, 61))
                p.addQuadCurve(to: point(84, 76), control: point(91, 67))
                p.addLine(to: point(16, 76))
                p.addQuadCurve(to: point(14, 46), control: point(9, 67))
                p.closeSubpath()
            }
            rect(13, 71, 74, 9, radius: 4, fill: wash)
            for offset: CGFloat in [0, 8, 16] {
                line([point(42 + offset, 53 + offset / 2), point(36 + offset, 58 + offset / 2)], shade, width: 3)
            }
        }

        func candle() {
            floor(at: 76, fill: color.tint)
            rect(32, 47, 36, 37, radius: 6, fill: cream)
            rect(39, 58, 22, 13, radius: 2, fill: wash)
            line([point(50, 47), point(50, 37)], color.accent, width: 2)
            fill(Color(hex: 0xF2B65B)) { p in
                p.move(to: point(50, 21))
                p.addCurve(to: point(50, 39), control1: point(57, 31), control2: point(58, 37))
                p.addQuadCurve(to: point(50, 21), control: point(40, 38))
                p.closeSubpath()
            }
        }

        func sunrise() {
            oval(33, 37, 34, 34, fill: Color(hex: 0xFFF1D2))
            fill(wash) { p in
                p.move(to: point(-100, 66))
                p.addCurve(to: point(20, 60), control1: point(-60, 66), control2: point(-20, 60))
                p.addCurve(to: point(74, 69), control1: point(38, 60), control2: point(54, 69))
                p.addCurve(to: point(200, 58), control1: point(96, 69), control2: point(154, 58))
                p.addLine(to: point(200, 200))
                p.addLine(to: point(-100, 200))
                p.closeSubpath()
            }
            fill(shade) { p in
                p.move(to: point(-100, 83))
                p.addCurve(to: point(30, 76), control1: point(-55, 83), control2: point(-15, 76))
                p.addCurve(to: point(81, 79), control1: point(48, 76), control2: point(63, 79))
                p.addCurve(to: point(200, 74), control1: point(119, 79), control2: point(166, 74))
                p.addLine(to: point(200, 200))
                p.addLine(to: point(-100, 200))
                p.closeSubpath()
            }
        }

        func notebook() {
            rect(20, 17, 55, 69, radius: 5, fill: shade)
            rect(22, 15, 51, 68, radius: 4, fill: cream)
            line([point(31, 16), point(31, 82)], wash, width: 1.5)
            for y: CGFloat in [33, 43, 53] {
                line([point(36, y), point(y == 53 ? 57 : 64, y)], shade, width: 1.8)
            }
            polygon([point(84, 23), point(89, 26), point(66, 76), point(60, 82), point(61, 73)], color.accent)
        }

        func tulips() {
            for (top, base, y): (CGFloat, CGFloat, CGFloat) in [(28, 42, 40), (50, 50, 28), (72, 58, 40)] {
                line([point(base, 79), point(top, y + 13)], green, width: 3.5)
                fill(shade) { p in
                    p.addLines([point(top - 10, y), point(top - 4, y + 5), point(top, y - 4),
                                point(top + 4, y + 5), point(top + 10, y), point(top + 10, y + 10)])
                    p.addQuadCurve(to: point(top - 10, y + 10), control: point(top, y + 25))
                    p.closeSubpath()
                }
            }
            polygon([point(35, 72), point(65, 72), point(61, 91), point(39, 91)], cream)
        }

        func salad() {
            oval(12, 14, 76, 76, fill: cream)
            oval(19, 21, 62, 62, fill: green)
            leaf(from: point(29, 45), to: point(46, 33), color: Color(hex: 0xC5DA9F))
            leaf(from: point(49, 73), to: point(69, 66), color: Color(hex: 0x53754A))
            oval(55, 30, 12, 12, fill: Color(hex: 0xD96D65))
            oval(30, 54, 13, 13, fill: Color(hex: 0xD96D65))
            oval(48, 45, 19, 17, fill: cream)
            oval(54, 50, 7, 7, fill: Color(hex: 0xF0B64D))
        }

        private func leaf(from start: CGPoint, to end: CGPoint, color: Color) {
            fill(color) { p in
                p.move(to: start)
                p.addQuadCurve(to: end, control: point(start.x + 1, end.y - 3))
                p.addQuadCurve(to: start, control: point(end.x, start.y + 4))
                p.closeSubpath()
            }
        }

        private func floor(at y: CGFloat, fill color: Color) {
            rect(-100, y, 300, 200 - y, fill: color)
        }

        private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

        private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: CGFloat = 0, fill: Color) {
            let rect = CGRect(x: x, y: y, width: w, height: h)
            context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(fill))
        }

        private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, fill: Color) {
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h)), with: .color(fill))
        }

        private func polygon(_ points: [CGPoint], _ color: Color) {
            fill(color) { p in
                p.addLines(points)
                p.closeSubpath()
            }
        }

        private func line(_ points: [CGPoint], _ color: Color, width: CGFloat) {
            stroke(color, width: width) { $0.addLines(points) }
        }

        private func fill(_ color: Color, _ draw: (inout Path) -> Void) {
            context.fill(Path(draw), with: .color(color))
        }

        private func stroke(_ color: Color, width: CGFloat, _ draw: (inout Path) -> Void) {
            context.stroke(Path(draw), with: .color(color), style: .init(lineWidth: width, lineCap: .round))
        }
    }
}

struct ChallengeArtStrip: View {
    let art: [ChallengeArt]
    let color: ChallengeColor
    let columns: Int
    let height: CGFloat

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: columns), spacing: 3) {
            ForEach(Array(art.enumerated()), id: \.offset) { _, item in
                ChallengeArtView(art: item, color: color).frame(height: height)
            }
        }
        .accessibilityHidden(true)
    }
}
