import SwiftUI

/// One day's sticky note. Only the ink animates.
struct StickyNote: View {
    let number: Int
    let color: ChallengeColor
    var mark: ChallengeDay.Mark?
    var drawsMark = false
    var size: CGFloat = 44

    var body: some View {
        let radius = size * 0.17
        let paper = color.notes[(number * 7 + (number >> 2) * 3) % 4]
        let corner = mark != nil && mark != .cross
        let fontSize = min(size * (number > 99 ? 0.35 : 0.44), 54)
        RoundedRectangle(cornerRadius: 1)
            .fill(paper)
            .overlay {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.06), location: 0),
                    .init(color: .clear, location: 0.16),
                    .init(color: .white.opacity(0.35), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomTrailing) {
                // The curl starts and ends at the two tangents of the paper's corner.
                Path { path in
                    path.move(to: CGPoint(x: 0, y: radius))
                    path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: radius * 0.4, y: radius * 0.4))
                    path.addLine(to: CGPoint(x: radius, y: radius))
                    path.closeSubpath()
                }
                .fill(.white.opacity(0.55))
                .frame(width: radius, height: radius)
            }
            .clipShape(.rect(cornerRadii: .init(topLeading: 1, bottomLeading: 2, bottomTrailing: radius, topTrailing: 1),
                             style: .circular))
            .shadow(color: .black.opacity(0.18), radius: 2, y: 3)
            .overlay(alignment: corner ? .topLeading : .center) {
                Text(String(number))
                    .font(.custom("Noteworthy-Light", fixedSize: corner ? fontSize * 0.54 : fontSize).bold())
                    .foregroundStyle(ChallengeColor.noteInk)
                    .padding(.leading, corner ? size * 0.06 : 0)
            }
            .overlay {
                if let mark {
                    NoteMark(mark: mark, draws: drawsMark)
                        .foregroundStyle(color.noteMark)
                        .frame(width: size * (corner ? 0.66 : 0.8), height: size * (corner ? 0.66 : 0.8))
                        .id(mark)
                }
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(Double(number * 37 % 9 - 4)))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Day \(number)")
            .accessibilityValue(mark?.title ?? "")
    }
}

private struct NoteMark: View {
    let mark: ChallengeDay.Mark
    var draws = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 24
            let box = path.boundingRect
            // The shapes don't all fill their 24 by 24 square evenly.
            path.offsetBy(dx: 12 - box.midX, dy: 12 - box.midY)
                .applying(CGAffineTransform(scaleX: unit, y: unit))
                .trim(from: 0, to: drawn || !draws || reduceMotion ? 1 : 0)
                .stroke(style: StrokeStyle(lineWidth: unit * 2.3, lineCap: .round, lineJoin: .round))
        }
        .onAppear {
            if draws && !reduceMotion {
                withAnimation(.easeOut(duration: 0.4).delay(0.15)) { drawn = true }
            } else {
                drawn = true
            }
        }
    }

    private var path: Path {
        Path { pen in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            switch mark {
            case .check:
                pen.addLines([point(3.5, 14), point(9, 20), point(21, 5.5)])
            case .cross:
                pen.addLines([point(4, 4), point(20, 20)])
                pen.move(to: point(20, 4))
                pen.addLine(to: point(4, 20))
            case .star:
                pen.addLines([point(12, 2.5), point(14.9, 8.8), point(21.7, 9.6), point(16.7, 14.3),
                              point(18, 21.1), point(12, 17.7), point(6, 21.1), point(7.3, 14.3),
                              point(2.3, 9.6), point(9.1, 8.8)])
                pen.closeSubpath()
            case .smile:
                pen.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 19))
                pen.move(to: point(7.5, 14))
                pen.addCurve(to: point(16.5, 14), control1: point(9.5, 17.5), control2: point(14.5, 17.5))
                for x: CGFloat in [8.5, 15.5] {
                    pen.move(to: point(x, 8.5))
                    pen.addLine(to: point(x, 10))
                }
            case .heart:
                pen.move(to: point(12, 21))
                pen.addCurve(to: point(2.5, 8), control1: point(5, 16), control2: point(2, 12))
                pen.addCurve(to: point(12, 8), control1: point(3, 4), control2: point(9, 3))
                pen.addCurve(to: point(21.5, 8), control1: point(15, 3), control2: point(21, 4))
                pen.addCurve(to: point(12, 21), control1: point(22, 12), control2: point(19, 16))
            }
        }
    }
}

struct ChallengeMarkPicker: View {
    let challenge: Challenge
    let day: ChallengeDay

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ChallengeDay.Mark.allCases) { mark in
                let selected = day.mark == mark
                Button {
                    let store = ChallengeStore.shared
                    guard let current = store.challenge(challenge.id), current.canCheck(day.day, today: store.today(for: current)) else { return }
                    store.setMark(mark, challenge: challenge.id, on: day.day)
                } label: {
                    NoteMark(mark: mark)
                        .frame(width: 28, height: 28)
                        .frame(width: 46, height: 46)
                        .background(challenge.color.tint, in: .rect(cornerRadius: 14))
                        .overlay { if selected { RoundedRectangle(cornerRadius: 14).strokeBorder(lineWidth: 2.5) } }
                }
                .buttonStyle(.plain)
                .foregroundStyle(challenge.color.accent)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(mark.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: 380)
    }
}

/// A ring split into one part per task.
struct ChallengeRing<Middle: View>: View {
    let done: Int
    let total: Int
    let color: ChallengeColor
    var size: CGFloat = 92
    var line: CGFloat = 10
    var track: Color?
    @ViewBuilder var middle: Middle

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = max(1, total)
        let circumference = CGFloat.pi * (size - line)
        let gap = count == 1 ? 0 : min(0.9 / CGFloat(count), line * 1.55 / circumference)
        ZStack {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .inset(by: line / 2)
                    .trim(from: gap / 2, to: 1 / CGFloat(count) - gap / 2)
                    .stroke(index < done ? color.accent : track ?? color.tint,
                            style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(360 * Double(index) / Double(count) - 90))
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: done)
            middle
        }
        .frame(width: size, height: size)
    }
}
