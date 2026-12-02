import CoreGraphics
import CoreText
import Foundation

/// Draws annotations into a Core Graphics context sized to the video rect.
/// Used both on screen (SwiftUI Canvas) and when burning drawings into a
/// recorded analysis, so both always look the same.
nonisolated enum AnnotationRenderer {
    static func draw(_ annotations: [Annotation], in ctx: CGContext, space: VideoSpace, selected: UUID? = nil) {
        for annotation in annotations {
            if annotation.id == selected { drawSelectionHalo(annotation, in: ctx, space: space) }
            draw(annotation, in: ctx, space: space)
        }
    }

    static func draw(_ annotation: Annotation, in ctx: CGContext, space: VideoSpace) {
        let style = annotation.style
        let width = max(1, CGFloat(style.width) * space.unit)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(style.color.cgColor)
        ctx.setFillColor(style.color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        // A thin dark outline keeps light colours readable on bright ice/floor.
        ctx.setShadow(offset: .zero, blur: width * 0.8, color: CGColor(gray: 0, alpha: 0.45))
        applyDash(style.dash, width: width, in: ctx)

        switch annotation.shape {
        case .path(let points):
            let view = points.map(space.toView)
            guard let first = view.first else { return }
            if view.count == 1 {
                ctx.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
                return
            }
            ctx.addLines(between: smooth(view))
            ctx.strokePath()
        case .line(let a, let b):
            ctx.move(to: space.toView(a))
            ctx.addLine(to: space.toView(b))
            ctx.strokePath()
        case .arrow(let a, let b):
            drawArrow(from: space.toView(a), to: space.toView(b), width: width, in: ctx)
        case .rect(let rect):
            ctx.stroke(space.toView(rect))
        case .circle(let center, let radius):
            let c = space.toView(center)
            let r = CGFloat(radius) * space.unit
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        case .text(let origin, let string, let fontSize):
            drawText(string, at: space.toView(origin), size: CGFloat(fontSize) * space.unit,
                     color: style.color, in: ctx)
        case .player(let center, let label, let radius):
            drawToken(label, at: space.toView(center), radius: CGFloat(radius) * space.unit, color: style.color,
                      rotation: space.labelRotation, in: ctx)
        case .ball(let center, let radius):
            drawBall(at: space.toView(center), radius: CGFloat(radius) * space.unit, color: style.color, in: ctx)
        case .spotlight(let keys):
            // Drawn as frozen at the playhead (`frozen(at:)`): one position.
            guard keys.count == 1, let key = keys.first else { return }
            drawSpotlight(at: space.toView(key.center), radius: CGFloat(key.radius) * space.unit,
                          width: width, color: style.color, size: space.size, in: ctx)
        }
    }

    private static func drawToken(_ label: String, at c: CGPoint, radius r: CGFloat, color: AnnotationColor,
                                  rotation: CGFloat, in ctx: CGContext) {
        ctx.setLineDash(phase: 0, lengths: [])
        let disc = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.fillEllipse(in: disc)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        ctx.setLineWidth(max(1, r * 0.12))
        ctx.strokeEllipse(in: disc.insetBy(dx: r * 0.06, dy: r * 0.06))
        guard !label.isEmpty else { return }
        let size = r * (label.count > 2 ? 0.75 : 1.0)
        let font = CTFontCreateWithName("SFProText-Bold" as CFString, size, nil)
        let ink = color.prefersDarkInk ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: rotation)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: -bounds.midX, y: bounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// A floorball: a disc with a thin outline and the holes.
    private static func drawBall(at c: CGPoint, radius r: CGFloat, color: AnnotationColor, in ctx: CGContext) {
        ctx.setLineDash(phase: 0, lengths: [])
        let disc = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.fillEllipse(in: disc)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        let ink = color.prefersDarkInk ? CGColor(gray: 0, alpha: 0.7) : CGColor(gray: 1, alpha: 0.85)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1, r * 0.1))
        ctx.strokeEllipse(in: disc.insetBy(dx: r * 0.05, dy: r * 0.05))
        ctx.setFillColor(ink)
        let hole = r * 0.17
        var centers = [c]
        for i in 0..<6 {
            let angle = CGFloat(i) * .pi / 3 + .pi / 6
            centers.append(CGPoint(x: c.x + cos(angle) * r * 0.55, y: c.y + sin(angle) * r * 0.55))
        }
        for p in centers { ctx.fillEllipse(in: CGRect(x: p.x - hole, y: p.y - hole, width: hole * 2, height: hole * 2)) }
    }

    private static func drawSpotlight(at c: CGPoint, radius r: CGFloat, width: CGFloat, color: AnnotationColor,
                                      size: CGSize, in ctx: CGContext) {
        let light = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addRect(CGRect(origin: .zero, size: size))
        ctx.addEllipse(in: light)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.38))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.strokeEllipse(in: light)
    }

    private static func applyDash(_ dash: StrokeDash, width: CGFloat, in ctx: CGContext) {
        switch dash {
        case .solid: ctx.setLineDash(phase: 0, lengths: [])
        case .dashed:
            ctx.setLineCap(.butt)
            ctx.setLineDash(phase: 0, lengths: [width * 3, width * 2])
        case .dotted: ctx.setLineDash(phase: 0, lengths: [0, width * 2])
        }
    }

    private static func drawArrow(from a: CGPoint, to b: CGPoint, width: CGFloat, in ctx: CGContext) {
        let angle = atan2(b.y - a.y, b.x - a.x)
        let headLength = max(width * 4, 12)
        let length = hypot(b.x - a.x, b.y - a.y)
        // Stop the shaft inside the head so a thick shaft does not poke out of the tip.
        let shaftEnd = length > headLength
            ? CGPoint(x: b.x - cos(angle) * headLength * 0.6, y: b.y - sin(angle) * headLength * 0.6)
            : a
        ctx.move(to: a)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        ctx.setLineDash(phase: 0, lengths: [])
        let spread = CGFloat.pi / 7
        ctx.move(to: b)
        ctx.addLine(to: CGPoint(x: b.x - cos(angle - spread) * headLength, y: b.y - sin(angle - spread) * headLength))
        ctx.addLine(to: CGPoint(x: b.x - cos(angle + spread) * headLength, y: b.y - sin(angle + spread) * headLength))
        ctx.closePath()
        ctx.fillPath()
    }

    private static func drawText(_ string: String, at origin: CGPoint, size: CGFloat, color: AnnotationColor, in ctx: CGContext) {
        let font = CTFontCreateWithName("SFProText-Bold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        ctx.setShadow(offset: .zero, blur: size * 0.15, color: CGColor(gray: 0, alpha: 0.8))
        var y = origin.y
        for line in string.split(separator: "\n", omittingEmptySubsequences: false) {
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: String(line), attributes: attributes))
            ctx.saveGState()
            // The context is y-down (UIKit); Core Text draws y-up.
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: origin.x, y: y + size)
            CTLineDraw(ctLine, ctx)
            ctx.restoreGState()
            y += size * 1.2
        }
    }

    private static func drawSelectionHalo(_ annotation: Annotation, in ctx: CGContext, space: VideoSpace) {
        var halo = annotation
        halo.style.color = .white
        halo.style.dash = .solid
        halo.style.width = annotation.style.width + 8
        ctx.saveGState()
        ctx.setAlpha(0.35)
        if case .spotlight = annotation.shape { return }
        if case .text = annotation.shape {
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.stroke(AnnotationGeometry.textBounds(annotation, in: space).insetBy(dx: -6, dy: -6))
        } else {
            draw(halo, in: ctx, space: space)
        }
        ctx.restoreGState()
    }

    /// Midpoint smoothing for freehand strokes.
    private static func smooth(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var result = [points[0]]
        for i in 1..<points.count - 1 {
            let p = points[i], n = points[i + 1]
            result.append(CGPoint(x: (p.x * 3 + n.x) / 4, y: (p.y * 3 + n.y) / 4))
            result.append(CGPoint(x: (p.x + n.x * 3) / 4, y: (p.y + n.y * 3) / 4))
        }
        result.append(points[points.count - 1])
        return result
    }
}
