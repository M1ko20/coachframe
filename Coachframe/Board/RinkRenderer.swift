import CoreGraphics

/// Draws an empty floorball rink (40 × 20 m, IFF markings) for the tactics board.
/// Like `AnnotationRenderer`, it draws into a top-down context, so the screen,
/// the exported image and a recorded analysis look the same.
nonisolated enum RinkLayout: String, CaseIterable, Codable, Sendable {
    /// The whole 40 × 20 m rink.
    case full
    /// One end, 20 × 20 m, for detail in a zone.
    case half

    /// Rink plus a 1 m margin, in metres. Its aspect ratio is the board's.
    var size: CGSize {
        switch self {
        case .full: CGSize(width: 42, height: 22)
        case .half: CGSize(width: 22, height: 22)
        }
    }

    /// The rink's x (metres) at the left edge of the board.
    var left: CGFloat {
        switch self {
        case .full: -1
        case .half: 19
        }
    }
}

nonisolated enum RinkRenderer {
    /// The full rink's size; see `RinkLayout.size`.
    static let size = RinkLayout.full.size

    static let surround = CGColor(srgbRed: 0.075, green: 0.078, blue: 0.086, alpha: 1)
    private static let floor = CGColor(srgbRed: 0.118, green: 0.129, blue: 0.145, alpha: 1)
    private static let boards = CGColor(gray: 1, alpha: 0.75)
    private static let lines = CGColor(gray: 1, alpha: 0.42)
    private static let goal = CGColor(gray: 1, alpha: 0.85)

    static func draw(in ctx: CGContext, rect: CGRect, layout: RinkLayout = .full) {
        let s = rect.width / layout.size.width
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - layout.left) * s, y: rect.minY + (y + 1) * s)
        }
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
            CGRect(origin: point(x0, y0), size: CGSize(width: (x1 - x0) * s, height: (y1 - y0) * s))
        }
        func dot(_ x: CGFloat, _ y: CGFloat, radius: CGFloat = 0.18) {
            let c = point(x, y)
            ctx.fillEllipse(in: CGRect(x: c.x - radius * s, y: c.y - radius * s, width: radius * 2 * s, height: radius * 2 * s))
        }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        ctx.setFillColor(surround)
        ctx.fill(rect)

        let rink = CGPath(roundedRect: box(0, 0, 40, 20), cornerWidth: 3 * s, cornerHeight: 3 * s, transform: nil)
        ctx.addPath(rink)
        ctx.setFillColor(floor)
        ctx.fillPath()

        ctx.setStrokeColor(lines)
        ctx.setFillColor(lines)
        ctx.setLineWidth(max(1.5, 0.07 * s))
        // Centre line, centre spot and face-off dots.
        ctx.move(to: point(20, 0))
        ctx.addLine(to: point(20, 20))
        ctx.strokePath()
        dot(20, 10, radius: 0.25)
        for x: CGFloat in [3.5, 20, 36.5] {
            dot(x, 1.5)
            dot(x, 18.5)
        }

        // Both ends, mirrored: goal area 4 × 5 m from 2.85 m, goalkeeper area 1 × 2.5 m, goal 1.6 m.
        for mirrored in [false, true] {
            func x(_ value: CGFloat) -> CGFloat { mirrored ? 40 - value : value }
            func area(_ x0: CGFloat, _ x1: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> CGRect {
                box(min(x(x0), x(x1)), y0, max(x(x0), x(x1)), y1)
            }
            ctx.setStrokeColor(lines)
            ctx.stroke(area(2.85, 6.85, 7.5, 12.5))
            ctx.stroke(area(3.5, 4.5, 8.75, 11.25))
            ctx.setStrokeColor(goal)
            ctx.setLineWidth(max(2, 0.1 * s))
            ctx.stroke(area(2.85, 3.5, 9.2, 10.8))
            ctx.setLineWidth(max(1.5, 0.07 * s))
        }

        ctx.addPath(rink)
        ctx.setStrokeColor(boards)
        ctx.setLineWidth(max(2, 0.12 * s))
        ctx.strokePath()
    }

    /// The rink and `annotations` as one image of `width` pixels.
    static func image(width: Int, annotations: [Annotation] = [], layout: RinkLayout = .full) -> CGImage? {
        let size = layout.size
        let height = Int((CGFloat(width) * size.height / size.width / 2).rounded()) * 2
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        draw(in: ctx, rect: bounds, layout: layout)
        AnnotationRenderer.draw(annotations, in: ctx, space: VideoSpace(size: bounds.size))
        return ctx.makeImage()
    }
}
