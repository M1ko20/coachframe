import CoreGraphics
import Foundation
import Observation

/// Plays the steps of a board one after another: each step is held, then the
/// players (tokens with the same id) move to their places in the next step.
/// Pure; covered by unit tests.
nonisolated enum BoardAnimation {
    /// How long each step stands still.
    static let hold: Double = 1.0
    /// How long the move to the next step takes.
    static let move: Double = 1.5

    static func duration(steps: Int) -> Double {
        guard steps > 0 else { return 0 }
        return hold * Double(steps) + move * Double(steps - 1)
    }

    /// What is on the board `time` seconds into playback, and which step it is in or heading to.
    static func frame(_ steps: [[Annotation]], at time: Double) -> (annotations: [Annotation], step: Int) {
        guard let first = steps.first else { return ([], 0) }
        guard steps.count > 1 else { return (first, 0) }
        var t = max(0, time)
        for index in steps.indices {
            if t < hold || index == steps.count - 1 { return (steps[index], index) }
            t -= hold
            if t < move {
                let p = ease(t / move)
                return (between(steps[index], steps[index + 1], progress: p), index + 1)
            }
            t -= move
        }
        return (steps[steps.count - 1], steps.count - 1)
    }

    /// The next step's drawing with its players and balls part of the way there. Other
    /// drawings switch over halfway; players and balls new in the next step appear then too.
    static func between(_ from: [Annotation], _ to: [Annotation], progress p: Double) -> [Annotation] {
        let previous = Dictionary(from.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Lines, arrows and text of the step before halfway, of the next step after.
        var result = (p < 0.5 ? from : to).filter { !$0.shape.isToken }
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p) }
        // Players and balls: the ones in both steps move, new ones appear halfway, leaving ones are gone.
        for annotation in to where annotation.shape.isToken {
            var moving = annotation
            switch (previous[annotation.id]?.shape, annotation.shape) {
            case (.player(let start, _, let startRadius)?, .player(let end, let label, let endRadius)):
                moving.shape = .player(center: mix(start, end), label: label, radius: startRadius + (endRadius - startRadius) * p)
            case (.ball(let start, let startRadius)?, .ball(let end, let endRadius)):
                moving.shape = .ball(center: mix(start, end), radius: startRadius + (endRadius - startRadius) * p)
            default:
                if p < 0.5 { continue }
            }
            result.append(moving)
        }
        return result
    }

    /// Smooth start and stop.
    static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// Playback state of a board, shared with the analysis recorder.
@Observable
final class BoardPlayer {
    /// Speeds offered for playback.
    static let speeds: [Double] = [0.5, 0.75, 1, 1.5, 2]

    private(set) var startedAt: Date?
    /// How fast animation time runs; changing it keeps the current position.
    private(set) var speed: Double = 1
    @ObservationIgnored private(set) var steps: [[Annotation]] = []
    /// Animation time at `startedAt` (after a speed change).
    @ObservationIgnored private var offset: Double = 0

    var isPlaying: Bool { startedAt != nil }

    func play(_ steps: [[Annotation]]) {
        self.steps = steps
        offset = 0
        startedAt = .now
    }

    func stop() { startedAt = nil }

    func setSpeed(_ speed: Double, at date: Date = .now) {
        if startedAt != nil {
            offset = time(at: date)
            startedAt = date
        }
        self.speed = speed
    }

    /// Animation time (seconds at 1×) since playback started.
    func time(at date: Date = .now) -> Double {
        guard let startedAt else { return 0 }
        return offset + date.timeIntervalSince(startedAt) * speed
    }

    var isFinished: Bool { time() >= BoardAnimation.duration(steps: steps.count) }

    func frame(at date: Date = .now) -> (annotations: [Annotation], step: Int) {
        BoardAnimation.frame(steps, at: time(at: date))
    }
}
