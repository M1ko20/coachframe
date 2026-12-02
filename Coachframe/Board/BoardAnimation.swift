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

    /// The next step's drawing with its players part of the way there. Drawings
    /// other than players switch over halfway; players new in the next step appear then too.
    static func between(_ from: [Annotation], _ to: [Annotation], progress p: Double) -> [Annotation] {
        let previous = Dictionary(from.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func isPlayer(_ annotation: Annotation) -> Bool {
            if case .player = annotation.shape { true } else { false }
        }
        // Lines, arrows and text of the step before halfway, of the next step after.
        var result = (p < 0.5 ? from : to).filter { !isPlayer($0) }
        // Players: the ones in both steps move, new ones appear halfway, leaving ones are gone.
        for annotation in to {
            guard case .player(let end, let label, let endRadius) = annotation.shape else { continue }
            if let old = previous[annotation.id], case .player(let start, _, let startRadius) = old.shape {
                var moving = annotation
                moving.shape = .player(center: CGPoint(x: start.x + (end.x - start.x) * p, y: start.y + (end.y - start.y) * p),
                                       label: label, radius: startRadius + (endRadius - startRadius) * p)
                result.append(moving)
            } else if p >= 0.5 {
                result.append(annotation)
            }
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
