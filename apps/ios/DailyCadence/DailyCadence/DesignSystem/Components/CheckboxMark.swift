import SwiftUI

/// The box of a checklist line on a card.
struct CheckboxMark: View {
    let isChecked: Bool
    let size: CGFloat
    let edge: Color

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.32)
            .strokeBorder(isChecked ? Color.DS.sageDeep : edge, lineWidth: 1.8)
            .background(isChecked ? Color.DS.sageDeep : .clear, in: .rect(cornerRadius: size * 0.32))
            .overlay {
                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(Color.DS.fgOnAccent)
                }
            }
            .frame(width: size, height: size)
    }
}

/// The same box where the text is UIKit's. Its color is the tint.
final class CheckboxControl: UIControl {
    var boxSize: CGFloat = 22 { didSet { if boxSize != oldValue { setNeedsDisplay() } } }
    /// Where the box starts, from the left.
    var boxInset: CGFloat = 0 { didSet { if boxInset != oldValue { setNeedsDisplay() } } }
    var edge = UIColor.label { didSet { if edge !== oldValue { setNeedsDisplay() } } }
    var onTap: () -> Void = {}

    var isChecked = false {
        didSet {
            accessibilityValue = isChecked ? "Done" : "Not done"
            if isChecked != oldValue { setNeedsDisplay() }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityValue = "Not done"
        addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onTap()
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

    override func accessibilityActivate() -> Bool {
        guard isUserInteractionEnabled else { return false }
        onTap()
        return true
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let box = CGRect(x: boxInset, y: (bounds.height - boxSize) / 2, width: boxSize, height: boxSize)
        guard isChecked else {
            edge.setStroke()
            let path = UIBezierPath(roundedRect: box.insetBy(dx: 0.9, dy: 0.9), cornerRadius: boxSize * 0.32 - 0.9)
            path.lineWidth = 1.8
            return path.stroke()
        }
        tintColor.setFill()
        UIBezierPath(roundedRect: box, cornerRadius: boxSize * 0.32).fill()
        let symbol = UIImage.SymbolConfiguration(pointSize: boxSize * 0.5, weight: .bold)
        guard let tick = UIImage(systemName: "checkmark", withConfiguration: symbol)?
            .withTintColor(UIColor(Color.DS.fgOnAccent), renderingMode: .alwaysOriginal) else { return }
        tick.draw(at: CGPoint(x: box.midX - tick.size.width / 2, y: box.midY - tick.size.height / 2))
    }
}
