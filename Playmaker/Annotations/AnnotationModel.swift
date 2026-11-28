import CoreGraphics
import Foundation

/// Annotation data model.
///
/// Geometry is in normalized video coordinates: (0, 0) is the top-left corner
/// of the frame and (1, 1) the bottom-right. Sizes that must stay
/// proportional (stroke width, font size, circle radius) are in "video units":
/// thousandths of the video height. Nothing depends on the on-screen size, so
/// drawings cannot drift when the layout changes.

nonisolated enum StrokeDash: String, Codable, CaseIterable, Sendable {
    case solid, dashed, dotted
}

nonisolated enum AnnotationColor: String, Codable, CaseIterable, Sendable {
    case red, orange, yellow, green, cyan, blue, white, black

    var rgb: (r: CGFloat, g: CGFloat, b: CGFloat) {
        switch self {
        case .red: (1.00, 0.23, 0.19)
        case .orange: (1.00, 0.58, 0.00)
        case .yellow: (1.00, 0.84, 0.04)
        case .green: (0.20, 0.84, 0.29)
        case .cyan: (0.20, 0.78, 0.98)
        case .blue: (0.04, 0.40, 1.00)
        case .white: (1.00, 1.00, 1.00)
        case .black: (0.00, 0.00, 0.00)
        }
    }

    var cgColor: CGColor { CGColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }
}

nonisolated struct AnnotationStyle: Codable, Hashable, Sendable {
    var color: AnnotationColor
    /// Stroke width in video units.
    var width: Double
    var dash: StrokeDash

    /// Available stroke widths in video units, thinnest first.
    static let widths: [Double] = [3, 6, 10, 16]
}

nonisolated enum AnnotationShape: Codable, Hashable, Sendable {
    /// Freehand stroke.
    case path([CGPoint])
    case line(CGPoint, CGPoint)
    case arrow(CGPoint, CGPoint)
    case rect(CGRect)
    /// Always round: centre in normalized coordinates, radius in video units.
    case circle(center: CGPoint, radius: Double)
    /// Top-left corner, text, font size in video units.
    case text(origin: CGPoint, string: String, fontSize: Double)
}

nonisolated struct Annotation: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var shape: AnnotationShape
    var style: AnnotationStyle
    /// Playhead position (seconds) when the annotation was created.
    var anchorTime: Double
    /// When the annotation is shown; `nil` means the whole video.
    var range: ClosedRange<Double>?

    func isVisible(at time: Double) -> Bool {
        range?.contains(time) ?? true
    }
}

nonisolated enum Tool: String, CaseIterable, Codable, Sendable {
    case select, pen, line, arrow, circle, rect, text

    var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .pen: "scribble"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .circle: "circle"
        case .rect: "rectangle"
        case .text: "textformat"
        }
    }

    var hasDash: Bool { self != .text && self != .select }

    static func defaultStyle(for tool: Tool) -> AnnotationStyle {
        switch tool {
        case .text: AnnotationStyle(color: .white, width: 6, dash: .solid)
        case .circle, .rect: AnnotationStyle(color: .yellow, width: 6, dash: .solid)
        default: AnnotationStyle(color: .red, width: 6, dash: .solid)
        }
    }
}

/// Text size in video units for a style width (the width picker doubles as text size).
nonisolated func textSize(forWidth width: Double) -> Double {
    switch width {
    case ..<4: 32
    case ..<8: 44
    case ..<12: 60
    default: 80
    }
}
