import CoreMedia
import Foundation

/// Time and frame arithmetic. Pure, no UI; covered by unit tests.
nonisolated enum FrameMath {
    /// Index of the frame shown at `seconds` for a given frame rate.
    static func frameIndex(at seconds: Double, fps: Double) -> Int {
        guard fps > 0, seconds.isFinite, seconds > 0 else { return 0 }
        // A small epsilon so a time exactly on a frame boundary lands on that frame.
        return Int((seconds * fps + 1e-6).rounded(.down))
    }

    /// Start time of a frame. Seeks aim for the middle of the frame so a
    /// decoder that rounds either way still shows the intended frame.
    static func seekTime(forFrame frame: Int, fps: Double) -> Double {
        guard fps > 0 else { return 0 }
        return (Double(max(0, frame)) + 0.5) / fps
    }

    static func clamp(_ seconds: Double, duration: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        return min(max(0, seconds), max(0, duration))
    }

    /// `m:ss`, `h:mm:ss` above an hour; `withFrames` appends `.ff`.
    static func timecode(_ seconds: Double, fps: Double = 0, withFrames: Bool = false) -> String {
        let safe = seconds.isFinite ? max(0, seconds) : 0
        let whole = Int(safe.rounded(.down))
        let h = whole / 3600
        let m = (whole % 3600) / 60
        let s = whole % 60
        var text = h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
        if withFrames, fps > 0 {
            let frame = frameIndex(at: safe, fps: fps) - frameIndex(at: Double(whole), fps: fps)
            text += String(format: ".%02d", max(0, frame))
        }
        return text
    }
}

extension CMTime {
    nonisolated var finiteSeconds: Double {
        let value = seconds
        return value.isFinite ? value : 0
    }
}
