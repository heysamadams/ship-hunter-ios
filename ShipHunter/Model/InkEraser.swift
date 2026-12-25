import CoreGraphics
import PencilKit

/// One erase, from finger down to finger up: cuts away only the ink inside the circle (Sam, 2026-12-25).
/// PencilKit's own eraser limits its width, so it couldn't be sure to match the circle on the screen.
struct InkEraser {
    private struct Line {
        let stroke: PKStroke
        /// Points along the original stroke. Every cut starts from these, so the writing doesn't change shape
        /// however often the circle passes over it.
        let points: [PKStrokePoint]
        /// The same points on the page.
        let places: [CGPoint]
        let box: CGRect
        var gone: [Bool]
        /// What is left of the stroke.
        var pieces: [PKStroke]
    }

    private static let spacing: CGFloat = 1.5
    /// Pieces with fewer points than this (about 5 pt) are crumbs, and go too.
    private static let crumb = 4

    private var lines: [Line]

    init(_ drawing: PKDrawing) {
        lines = drawing.strokes.map { s in
            var points = Array(s.path.interpolatedPoints(by: .distance(Self.spacing)))
            if points.isEmpty { points = Array(s.path) }
            let places = points.map { $0.location.applying(s.transform) }
            let xs = places.map(\.x), ys = places.map(\.y)
            let x = xs.min() ?? 0, y = ys.min() ?? 0
            return Line(stroke: s, points: points, places: places,
                        box: CGRect(x: x, y: y, width: (xs.max() ?? 0) - x, height: (ys.max() ?? 0) - y),
                        gone: Array(repeating: false, count: points.count), pieces: [s])
        }
    }

    var drawing: PKDrawing { PKDrawing(strokes: lines.flatMap(\.pieces)) }

    /// Erases under a circle that moved from `a` to `b`. Returns whether any ink went.
    mutating func erase(from a: CGPoint, to b: CGPoint, radius: CGFloat) -> Bool {
        let swept = CGRect(x: min(a.x, b.x) - radius, y: min(a.y, b.y) - radius,
                           width: abs(a.x - b.x) + 2 * radius, height: abs(a.y - b.y) + 2 * radius)
        var changed = false
        for i in lines.indices where Self.touch(lines[i].box, swept) {
            var cut = false
            for j in lines[i].places.indices where !lines[i].gone[j] {
                if Self.distance(lines[i].places[j], a, b) <= radius {
                    lines[i].gone[j] = true
                    cut = true
                }
            }
            if cut {
                lines[i].pieces = Self.pieces(of: lines[i])
                changed = true
            }
        }
        return changed
    }

    private static func pieces(of line: Line) -> [PKStroke] {
        line.points.indices.split { line.gone[$0] }.filter { $0.count >= crumb }.map { run in
            PKStroke(ink: line.stroke.ink,
                     path: PKStrokePath(controlPoints: run.map { line.points[$0] }, creationDate: line.stroke.path.creationDate),
                     transform: line.stroke.transform, mask: line.stroke.mask)
        }
    }

    /// Unlike CGRect.intersects, also true for a perfectly straight line, whose box has no width or height.
    private static func touch(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX <= b.maxX && a.maxX >= b.minX && a.minY <= b.maxY && a.maxY >= b.minY
    }

    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
        let t = l2 == 0 ? 0 : min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }
}
