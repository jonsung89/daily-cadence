import CoreGraphics
import Foundation

/// One undo step per gesture, layout or run of typing.
struct BoardHistory {
    private var pages: [VisionBoard]
    private var index = 0
    private var group: UUID?

    init(_ board: VisionBoard) { pages = [board] }

    var board: VisionBoard { pages[index] }
    var canUndo: Bool { index > 0 }
    var canRedo: Bool { index + 1 < pages.count }

    @discardableResult
    mutating func change(group id: UUID? = nil, _ edit: (inout VisionBoard) -> Void) -> Bool {
        var page = board
        edit(&page)
        guard page != board else { return false }
        pages.removeSubrange((index + 1)...)
        if id != nil, group == id { pages.removeLast() }
        if pages.last != page { pages.append(page); group = id } else { group = nil }
        if pages.count > 41 { pages.removeFirst() }
        index = pages.count - 1
        return true
    }

    mutating func undo() { if canUndo { index -= 1; group = nil } }
    mutating func redo() { if canRedo { index += 1; group = nil } }
}

extension VisionBoard {
    mutating func arrange(_ choice: Layout) {
        layout = choice
        let slots = items.indices.filter { items[$0].photo != nil }
        let count = slots.count
        guard count > 0 else { return }

        let collage = Self.grid(choice == .magazine ? max(0, count - 3) : count,
                                from: choice == .magazine ? magazineSplit(count) : 0)

        for (i, slot) in slots.enumerated() {
            var item = items[slot]
            item.scale = 1
            item.rotation = 0
            item.framed = false
            let rect: CGRect
            switch choice {
            case .collage:
                rect = collage[i]
            case .magazine:
                let split = magazineSplit(count)
                if i == 0 {
                    rect = CGRect(x: 0, y: 0, width: Self.width, height: split)
                } else if i < 3 {
                    item.framed = true
                    item.rotation = i == 1 ? -5 : 5
                    let h = min(166, split * 0.48)
                    rect = CGRect(x: i == 1 ? 24 : 226, y: i == 1 ? split - h - 8 : split * 0.2,
                                  width: h * 138 / 166, height: h)
                } else {
                    rect = collage[i - 3]
                }
            case .polaroids:
                let rows = (count + 2) / 3
                let step = min(152, 730 / Double(rows))
                let height = min(158, step * 1.07)
                let width = min(124, height * 0.88)
                let col = i % 3, row = i / 3
                let columns = min(3, count - row * 3)
                let jitter = Double(i * 53 % 23 - 11) * step / 152
                let x = 195 + (Double(col) - Double(columns - 1) / 2) * 120
                let y = (Self.height - step * Double(rows - 1)) / 2 + Double(row) * step + jitter
                rect = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
                item.rotation = Double(i * 47 % 19 - 9)
                item.framed = true
            }
            item.center = CGPoint(x: rect.midX, y: rect.midY)
            item.size = rect.size
            items[slot] = item
        }
    }

    private func magazineSplit(_ count: Int) -> Double {
        count <= 3 ? Self.height : min(456, Self.height * 5 / Double(5 + (count - 1) / 3))
    }

    /// Fills the page below `top`, in the rows that leave the photos closest
    /// to an everyday shape. Rows with fewer photos come first.
    static func grid(_ count: Int, from top: Double = 0) -> [CGRect] {
        guard count > 0 else { return [] }
        func rows(_ rows: Int) -> [Int] { (0..<rows).map { count / rows + ($0 >= rows - count % rows ? 1 : 0) } }
        func distance(_ rows: [Int]) -> Double {
            let rowHeight = (height - top) / Double(rows.count)
            return rows.reduce(0) { $0 + Double($1) * abs(log(width / Double($1) / rowHeight / 0.85)) }
        }
        let best = (1...count).map(rows).min { distance($0) < distance($1) } ?? [count]
        let rowHeight = (height - top) / Double(best.count)
        return best.enumerated().flatMap { row, columns in
            (0..<columns).map { column in
                let cell = width / Double(columns)
                return CGRect(x: Double(column) * cell, y: top + Double(row) * rowHeight, width: cell, height: rowHeight)
            }
        }
    }
}

extension VisionBoard.Item {
    /// Keep the point between both fingers under them as they turn and spread.
    func transformed(from start: CGPoint, to end: CGPoint, zoom: Double = 1, degrees: Double = 0) -> Self {
        var item = self
        item.scale = min(5, max(0.2, scale * zoom))
        item.rotation = (rotation + degrees).truncatingRemainder(dividingBy: 360)
        let delta = CGPoint(x: center.x - start.x, y: center.y - start.y)
            .applying(CGAffineTransform(rotationAngle: degrees * .pi / 180))
        item.center = CGPoint(x: end.x + delta.x * item.scale / scale, y: end.y + delta.y * item.scale / scale)
        return item
    }

    var transform: CGAffineTransform {
        CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: rotation * .pi / 180).scaledBy(x: scale, y: scale)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
    }

    var bounds: CGRect { CGRect(origin: .zero, size: size).applying(transform) }

    func overlaps(_ other: Self) -> Bool {
        !bounds.intersection(other.bounds).isEmpty && outline.intersects(other.outline)
    }

    var outline: CGPath {
        var matrix = transform
        if case .stroke(let line) = kind {
            return line.path.copy(strokingWithWidth: line.width, lineCap: .round, lineJoin: .round, miterLimit: 1, transform: matrix)
        }
        return CGPath(rect: CGRect(origin: .zero, size: size), transform: &matrix)
    }

    /// Apply snapping to the preview only. Moving away releases the snap.
    mutating func snap(turning: Bool = false) -> Bool {
        let straight = (rotation / 90).rounded() * 90
        let aligned = turning && abs(straight - rotation) <= 3
        if aligned { rotation = straight.truncatingRemainder(dividingBy: 360) }
        let frame = bounds
        func shift(_ low: Double, _ middle: Double, _ high: Double, _ length: Double) -> Double? {
            [length / 2 - middle, -low, length - high].first { abs($0) < 4 }
        }
        let x = shift(frame.minX, center.x, frame.maxX, VisionBoard.width)
        let y = shift(frame.minY, center.y, frame.maxY, VisionBoard.height)
        center.x += x ?? 0
        center.y += y ?? 0
        return aligned || x != nil || y != nil
    }

    mutating func keepReachable() {
        center.x = min(VisionBoard.width - 8, max(8, center.x))
        center.y = min(VisionBoard.height - 8, max(8, center.y))
    }

    static func drawing(_ points: [CGPoint], color: UInt32, width: Double) -> Self? {
        guard let first = points.first else { return nil }
        var frame = CGRect(origin: first, size: .zero)
        for point in points { frame = frame.union(CGRect(origin: point, size: .zero)) }
        frame = frame.insetBy(dx: -width / 2, dy: -width / 2)
        var local: [CGPoint] = []
        for (i, point) in points.enumerated() {
            let p = CGPoint(x: ((point.x - frame.minX) * 10).rounded() / 10, y: ((point.y - frame.minY) * 10).rounded() / 10)
            // The curve is smoothed, so closer points only make the file bigger.
            if let last = local.last, i < points.count - 1 || p == last, hypot(p.x - last.x, p.y - last.y) < 2.5 { continue }
            local.append(p)
        }
        return Self(center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size,
                    kind: .stroke(.init(color: color, width: width, points: local)))
    }
}

extension VisionBoard.Stroke {
    var path: CGPath {
        let line = CGMutablePath()
        guard let first = points.first, let last = points.last else { return line }
        line.move(to: first)
        for (a, b) in zip(points, points.dropFirst()) {
            line.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        line.addLine(to: points.count == 1 ? CGPoint(x: last.x + 0.01, y: last.y) : last)
        return line
    }
}
