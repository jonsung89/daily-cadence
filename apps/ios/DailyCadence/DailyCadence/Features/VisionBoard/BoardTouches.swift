import SwiftUI

struct BoardPen: Equatable {
    var color: UInt32 = 0xFFF8F6
    var width = 4.0
    var erasing = false
}

struct BoardTouches: UIViewRepresentable {
    let session: BoardSession
    let scale: CGFloat

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.isMultipleTouchEnabled = true
        (view.session, view.scale) = (session, scale)
    }

    final class Surface: UIView {
        var session: BoardSession!
        var scale: CGFloat = 1
        private var fingers: [UITouch] = []
        private var start: [CGPoint] = []
        private var original: VisionBoard.Item?
        private var tapped: UUID?
        private var corner = false
        private var moved = false
        private var snapped = false
        private var drawing: BoardPen?
        private var points: [CGPoint] = []
        private let ink = CAShapeLayer()
        private let feedback = UIImpactFeedbackGenerator(style: .light)

        private var locations: [CGPoint] { fingers.map { $0.location(in: self) } }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            let limit = session.tool == .draw ? 1 : 2
            guard drawing == nil, fingers.count < limit else { return }
            let first = fingers.isEmpty
            fingers.append(contentsOf: touches.prefix(limit - fingers.count))
            guard !fingers.isEmpty else { return }
            start = locations
            if !first {
                if let preview = session.preview { original = preview }
                if var item = original { snapped = item.snap(turning: true) }
                return
            }
            let point = start[0]
            drawing = session.tool == .draw ? session.pen : nil
            if let pen = drawing {
                ink.fillColor = nil
                ink.strokeColor = pen.erasing ? UIColor.systemGray.withAlphaComponent(0.6).cgColor : UIColor(hex: pen.color).cgColor
                ink.lineWidth = pen.erasing ? 20 : pen.width
                ink.lineCap = .round
                ink.lineJoin = .round
                layer.addSublayer(ink)
                append(point)
                return
            }
            let chosen = session.board.items.first { $0.id == session.selection }
            let radius = 22 / max(0.1, scale)
            if let chosen {
                let handle = CGPoint(x: chosen.size.width, y: chosen.size.height).applying(chosen.transform)
                corner = hypot(handle.x - point.x, handle.y - point.y) <= radius
            }
            let front = session.board.items.last { $0.contains(point, radius: radius) }
            tapped = corner ? chosen?.id : front?.id
            original = corner || chosen?.contains(point, radius: 0) == true ? chosen : front
            if var item = original { snapped = item.snap(turning: corner || fingers.count == 2) }
            feedback.prepare()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let initial = start.first, let current = locations.first else { return }
            if drawing != nil { append(current); return }
            guard let original else { return }
            guard moved || fingers.count == 2 || hypot(current.x - initial.x, current.y - initial.y) > 2 else { return }
            if !moved { session.select(original.id) }
            moved = true
            var item: VisionBoard.Item
            if fingers.count == 2 || corner {
                let a = fingers.count == 2 ? start[1] : original.center
                let b = fingers.count == 2 ? locations[1] : original.center
                let distance = max(1, hypot(initial.x - a.x, initial.y - a.y))
                let zoom = hypot(current.x - b.x, current.y - b.y) / distance
                let turn = atan2(current.y - b.y, current.x - b.x) - atan2(initial.y - a.y, initial.x - a.x)
                item = original.transformed(from: a, to: b, zoom: zoom, degrees: turn * 180 / .pi)
            } else {
                item = original.transformed(from: initial, to: current)
            }
            item.keepReachable()
            let onGuide = item.snap(turning: fingers.count == 2 || corner)
            if onGuide && !snapped { feedback.impactOccurred(intensity: 0.55) }
            snapped = onGuide
            session.preview = item
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard fingers.contains(where: touches.contains) else { return }
            fingers.removeAll { touches.contains($0) }
            if !fingers.isEmpty {
                start = locations
                corner = false
                if let preview = session.preview { original = preview }
                return
            }
            if let pen = drawing {
                if pen.erasing {
                    session.remove(session.board.erased(by: points))
                } else if let line = VisionBoard.Item.drawing(points, color: pen.color, width: pen.width) {
                    session.append(line)
                }
            } else if moved, let item = session.preview {
                session.replace(item)
            } else {
                session.select(tapped, tap: true)
            }
            reset()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            if fingers.contains(where: touches.contains) { reset() }
        }

        private func reset() {
            (fingers, start, points) = ([], [], [])
            (original, tapped, drawing) = (nil, nil, nil)
            (corner, moved, snapped) = (false, false, false)
            ink.removeFromSuperlayer()
            ink.path = nil
            session.preview = nil
        }

        private func append(_ point: CGPoint) {
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 1 { return }
            points.append(point)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ink.path = VisionBoard.Stroke(color: 0, width: ink.lineWidth, points: points).path
            CATransaction.commit()
        }
    }
}

extension VisionBoard.Item {
    func contains(_ point: CGPoint, radius: CGFloat) -> Bool {
        let local = point.applying(transform.inverted())
        let rect = CGRect(origin: .zero, size: size)
        let target = rect.insetBy(dx: min(0, size.width / 2 - radius / scale), dy: min(0, size.height / 2 - radius / scale))
        guard target.contains(local) else { return false }
        if case .stroke(let stroke) = kind {
            return stroke.path.copy(strokingWithWidth: stroke.width + 16 / scale, lineCap: .round,
                                    lineJoin: .round, miterLimit: 1).contains(local)
        }
        return true
    }
}

extension VisionBoard {
    /// Intersect the painted paths, including the gaps between touch events.
    func erased(by points: [CGPoint]) -> Set<UUID> {
        let sweep = Stroke(color: 0, width: 20, points: points).path
            .copy(strokingWithWidth: 20, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return Set(items.compactMap { item in
            guard case .stroke = item.kind, item.bounds.intersects(sweep.boundingBox) else { return nil }
            return item.outline.intersects(sweep) ? item.id : nil
        })
    }
}
