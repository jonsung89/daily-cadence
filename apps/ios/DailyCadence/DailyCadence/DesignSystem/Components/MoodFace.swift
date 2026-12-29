import SwiftUI

struct MoodFace: View {
    let mood: NoteDetails.Mood
    var size: CGFloat = 44
    var isSelected: Bool = true

    private var pigment: Color {
        switch mood {
        case .awful: Color(hex: 0xD39D9A)
        case .low: Color(hex: 0xC4AFCC)
        case .okay: Color(hex: 0xE3C288)
        case .good: Color(hex: 0xB8C6A1)
        case .great: Color(hex: 0xA3C8B9)
        }
    }

    var body: some View {
        Canvas { [pigment, mood] context, bounds in
            let unit = min(bounds.width, bounds.height)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: unit * x, y: unit * y)
            }
            let disk = CGRect(origin: .zero, size: CGSize(width: unit, height: unit))
            context.fill(Path(ellipseIn: disk.insetBy(dx: unit * 0.04, dy: unit * 0.04)),
                         with: .color(pigment))
            let ink = Color(hex: 0x2C2620)
            for x in [CGFloat(0.34), 0.66] {
                let center = point(x, 0.39)
                let eye = CGRect(x: center.x - unit * 0.04, y: center.y - unit * 0.04,
                                 width: unit * 0.08, height: unit * 0.08)
                context.fill(Path(ellipseIn: eye), with: .color(ink))
            }

            let bend = CGFloat(mood.rawValue - NoteDetails.Mood.okay.rawValue) * 0.10
            var mouth = Path()
            mouth.move(to: point(0.31, 0.62))
            mouth.addQuadCurve(to: point(0.69, 0.62), control: point(0.50, 0.62 + bend))
            context.stroke(mouth, with: .color(ink),
                           style: StrokeStyle(lineWidth: unit * 0.045, lineCap: .round))
        }
        .frame(width: size, height: size)
        .opacity(isSelected ? 1 : 0.65)
        .accessibilityLabel(mood.title)
    }
}
