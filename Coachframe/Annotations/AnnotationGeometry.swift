import CoreGraphics
import Foundation

/// Maps between normalized video coordinates and points in a drawn video rect,
/// and answers hit tests. Pure; covered by unit tests.
nonisolated struct VideoSpace: Sendable {
    /// Size of the video as drawn (points or pixels).
    var size: CGSize
    /// Turn applied to player numbers so they read upright when the whole drawing
    /// is shown turned (tactics board in portrait). Radians.
    var labelRotation: CGFloat = 0

    /// One video unit (thousandth of the video height) in drawn points.
    var unit: CGFloat { size.height / 1000 }

    func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * size.width, y: p.y * size.height)
    }

    func toVideo(_ p: CGPoint) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: p.x / size.width, y: p.y / size.height)
    }

    func toView(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * size.width, y: r.minY * size.height,
               width: r.width * size.width, height: r.height * size.height)
    }
}

nonisolated enum AnnotationGeometry {
    /// Rectangle spanned by two normalized points, standardized.
    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Circle radius in video units from the centre to a drag point, so the
    /// circle stays round whatever the video's aspect ratio.
    static func circleRadius(center: CGPoint, to point: CGPoint, aspect: CGFloat) -> Double {
        let dx = (point.x - center.x) * aspect // width in heights
        let dy = point.y - center.y
        return Double(hypot(dx, dy)) * 1000
    }

    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let lengthSquared = ab.x * ab.x + ab.y * ab.y
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lengthSquared))
        return hypot(p.x - (a.x + t * ab.x), p.y - (a.y + t * ab.y))
    }

    /// Whether a point in view coordinates touches an annotation drawn in `space`.
    static func hitTest(_ annotation: Annotation, at point: CGPoint, in space: VideoSpace, tolerance: CGFloat = 16,
                        time: Double? = nil) -> Bool {
        let reach = tolerance + CGFloat(annotation.style.width) * space.unit / 2
        switch annotation.shape {
        case .path(let points):
            let view = points.map(space.toView)
            if view.count == 1 { return hypot(point.x - view[0].x, point.y - view[0].y) <= reach }
            return zip(view, view.dropFirst()).contains { distance(from: point, toSegment: $0, $1) <= reach }
        case .line(let a, let b), .arrow(let a, let b):
            return distance(from: point, toSegment: space.toView(a), space.toView(b)) <= reach
        case .rect(let rect):
            let r = space.toView(rect)
            let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                           CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            return (0..<4).contains { distance(from: point, toSegment: corners[$0], corners[($0 + 1) % 4]) <= reach }
        case .circle(let center, let radius):
            let c = space.toView(center)
            let r = CGFloat(radius) * space.unit
            return abs(hypot(point.x - c.x, point.y - c.y) - r) <= reach
        case .text:
            return textBounds(annotation, in: space).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .player(let center, _, let radius):
            let c = space.toView(center)
            return hypot(point.x - c.x, point.y - c.y) <= CGFloat(radius) * space.unit + tolerance / 2
        case .ball(let center, let radius):
            // Small on screen: the touch area stays finger sized.
            let c = space.toView(center)
            return hypot(point.x - c.x, point.y - c.y) <= max(CGFloat(radius) * space.unit + tolerance, 26)
        case .spotlight(let keys):
            guard let key = Spotlight.key(keys, at: time ?? keys.first?.time ?? 0) else { return false }
            let c = space.toView(key.center)
            return hypot(point.x - c.x, point.y - c.y) <= CGFloat(key.radius) * space.unit + tolerance
        }
    }

    /// Approximate text block bounds in view coordinates.
    static func textBounds(_ annotation: Annotation, in space: VideoSpace) -> CGRect {
        guard case .text(let origin, let string, let fontSize) = annotation.shape else { return .null }
        let size = CGFloat(fontSize) * space.unit
        let lines = string.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 0
        let o = space.toView(origin)
        return CGRect(x: o.x, y: o.y, width: CGFloat(longest) * size * 0.58, height: CGFloat(max(lines.count, 1)) * size * 1.2)
    }

    /// The annotation moved by a normalized offset.
    static func translated(_ shape: AnnotationShape, by d: CGVector) -> AnnotationShape {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.dx, y: p.y + d.dy) }
        switch shape {
        case .path(let points): return .path(points.map(move))
        case .line(let a, let b): return .line(move(a), move(b))
        case .arrow(let a, let b): return .arrow(move(a), move(b))
        case .rect(let r): return .rect(r.offsetBy(dx: d.dx, dy: d.dy))
        case .circle(let c, let radius): return .circle(center: move(c), radius: radius)
        case .text(let o, let s, let f): return .text(origin: move(o), string: s, fontSize: f)
        case .player(let c, let label, let r): return .player(center: move(c), label: label, radius: r)
        case .ball(let c, let r): return .ball(center: move(c), radius: r)
        case .spotlight(let keys):
            return .spotlight(keys.map { SpotlightKey(time: $0.time, center: move($0.center), radius: $0.radius) })
        }
    }

    /// Drops points closer than `minDistance` (view points) to the previous kept point.
    static func simplify(_ points: [CGPoint], minDistance: CGFloat) -> [CGPoint] {
        guard var last = points.first else { return [] }
        var result = [last]
        for p in points.dropFirst() where hypot(p.x - last.x, p.y - last.y) >= minDistance {
            result.append(p)
            last = p
        }
        if let end = points.last, result.last != end, points.count > 1 { result.append(end) }
        return result
    }
}
