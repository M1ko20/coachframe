import Foundation

/// Which part of the recording is safely on disk, and how a "last N seconds"
/// request maps onto it. Pure; covered by unit tests.
///
/// Times are seconds of recording time: 0 is the first video frame.
nonisolated struct SegmentIndex: Codable, Sendable, Equatable {
    struct Segment: Codable, Sendable, Equatable {
        var start: Double
        var duration: Double
        var byteOffset: Int
        var byteCount: Int
        var end: Double { start + duration }
    }

    private(set) var segments: [Segment] = []
    /// Size of the initialization segment at the start of the file.
    var initByteCount = 0

    /// End of the last segment written: everything before it can be played.
    var flushedDuration: Double { segments.last?.end ?? 0 }

    mutating func append(start: Double, duration: Double, byteCount: Int) {
        let offset = segments.last.map { $0.byteOffset + $0.byteCount } ?? initByteCount
        // Reports can be missing timing for audio-only fragments; continue from the last end.
        let safeStart = start.isFinite ? start : flushedDuration
        let safeDuration = duration.isFinite && duration > 0 ? duration : 0
        segments.append(Segment(start: safeStart, duration: safeDuration, byteOffset: offset, byteCount: byteCount))
    }

    /// The window for a clip of `length` seconds ending at `end` (default: the
    /// latest flushed moment), clamped to what is on disk.
    func clipWindow(length: Double, endingAt end: Double? = nil) -> ClosedRange<Double>? {
        let available = flushedDuration
        guard available > 0, length > 0 else { return nil }
        let clipEnd = min(end ?? available, available)
        let clipStart = max(0, clipEnd - length)
        guard clipEnd > clipStart else { return nil }
        return clipStart...clipEnd
    }
}

/// Clip length presets for the bench.
nonisolated enum ClipLength: Int, CaseIterable, Codable, Sendable {
    case s10 = 10, s20 = 20, s30 = 30, s60 = 60
    var seconds: Double { Double(rawValue) }
}

/// The clip window for a marker added after the game (analysis): `length` seconds
/// ending `after` seconds past the marker, kept inside the video.
nonisolated enum MarkerClipWindow {
    static func window(at time: Double, length: Double, after: Double, duration: Double) -> ClosedRange<Double>? {
        guard duration > 0, length > 0 else { return nil }
        let start = max(0, min(time + after, duration) - length)
        let end = min(duration, start + length)
        guard end > start else { return nil }
        return start...end
    }
}
