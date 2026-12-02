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

    /// Light colours take black text (player numbers).
    var prefersDarkInk: Bool { [.yellow, .white, .cyan, .green, .orange].contains(self) }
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
    /// A player on the tactics board: filled disc with a number. Radius in video units.
    case player(center: CGPoint, label: String, radius: Double)
    /// A floorball on the tactics board. Radius in video units.
    case ball(center: CGPoint, radius: Double)
    /// A light on a moving player in a video: where they are over time (tracked).
    case spotlight([SpotlightKey])
}

/// Where a spotlight is at one moment (playhead seconds).
nonisolated struct SpotlightKey: Codable, Hashable, Sendable {
    var time: Double
    var center: CGPoint
    /// Video units.
    var radius: Double
}

nonisolated enum Spotlight {
    /// After the last tracked position the light stays this long.
    static let hold: Double = 0.6

    /// The interpolated position at `time`, or nil when the light is off.
    static func key(_ keys: [SpotlightKey], at time: Double) -> SpotlightKey? {
        guard let first = keys.first, let last = keys.last,
              time >= first.time - 0.001, time <= last.time + hold else { return nil }
        guard let index = keys.firstIndex(where: { $0.time > time }) else { return last }
        guard index > 0 else { return first }
        let a = keys[index - 1], b = keys[index]
        let t = (time - a.time) / max(b.time - a.time, 0.0001)
        return SpotlightKey(time: time,
                            center: CGPoint(x: a.center.x + (b.center.x - a.center.x) * t,
                                            y: a.center.y + (b.center.y - a.center.y) * t),
                            radius: a.radius + (b.radius - a.radius) * t)
    }
}

extension Array where Element == Annotation {
    /// The drawings as they look at `time`: each spotlight reduced to its one
    /// position then (or left out when it is off). Renderers draw the result.
    nonisolated func frozen(at time: Double) -> [Annotation] {
        compactMap { annotation in
            guard case .spotlight(let keys) = annotation.shape else { return annotation }
            guard let key = Spotlight.key(keys, at: time) else { return nil }
            var still = annotation
            still.shape = .spotlight([key])
            return still
        }
    }

    nonisolated var hasSpotlights: Bool {
        contains { if case .spotlight = $0.shape { true } else { false } }
    }
}

extension AnnotationShape {
    /// Players and balls: pieces on the board that a finger moves, whatever the tool.
    nonisolated var isToken: Bool {
        switch self {
        case .player, .ball: true
        default: false
        }
    }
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
    case select, pen, line, arrow, circle, rect, text, player, ball, spotlight
    /// Removes the drawings it touches. Has its own button under the style, not a place in the list.
    case eraser

    /// Tools on the tactics board (no video to track).
    static let boardTools: [Tool] = allCases.filter { $0 != .spotlight && $0 != .eraser }
    /// Tools over a video.
    static let videoTools: [Tool] = allCases.filter { $0 != .player && $0 != .ball && $0 != .eraser }

    var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .pen: "scribble"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .circle: "circle"
        case .rect: "rectangle"
        case .text: "textformat"
        case .player: "person.crop.circle"
        case .ball: "circle.dotted.circle"
        case .spotlight: "smallcircle.filled.circle"
        case .eraser: "eraser"
        }
    }

    var hasDash: Bool { ![.text, .select, .player, .ball, .spotlight, .eraser].contains(self) }

    static func defaultStyle(for tool: Tool) -> AnnotationStyle {
        switch tool {
        case .text: AnnotationStyle(color: .white, width: 6, dash: .solid)
        case .circle, .rect, .spotlight: AnnotationStyle(color: .yellow, width: 6, dash: .solid)
        case .player: AnnotationStyle(color: .blue, width: 6, dash: .solid)
        case .ball: AnnotationStyle(color: .white, width: 6, dash: .solid)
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

/// Player token radius in video units for a style width (the width picker doubles as size).
nonisolated func tokenRadius(forWidth width: Double) -> Double {
    switch width {
    case ..<4: 20
    case ..<8: 26
    case ..<12: 34
    default: 44
    }
}

/// Ball radius in video units for a style width: about half a player token.
nonisolated func ballRadius(forWidth width: Double) -> Double {
    switch width {
    case ..<4: 10
    case ..<8: 13
    case ..<12: 17
    default: 22
    }
}

/// The lowest number not yet used by a token of `color`.
nonisolated func nextTokenLabel(in annotations: [Annotation], color: AnnotationColor) -> String {
    let used = Set(annotations.compactMap { annotation -> Int? in
        guard annotation.style.color == color, case .player(_, let label, _) = annotation.shape else { return nil }
        return Int(label)
    })
    return String((1...).first { !used.contains($0) }!)
}
