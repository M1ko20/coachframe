import AVFoundation
import Vision

/// Follows a player through the video from the moment the coach taps them,
/// so a spotlight can stay on them. Runs Vision's object tracker on the
/// decoded frames, ahead of playback.
nonisolated enum SpotlightTracker {
    /// How far ahead one tap follows the player.
    static let maxDuration: Double = 8
    /// Below this the tracker has lost the player.
    static let minConfidence: Float = 0.3
    /// Height of the box around the tapped player, as a share of the frame height.
    static let boxHeight: CGFloat = 0.12

    struct Position: Sendable, Equatable {
        /// Seconds in the file.
        var time: Double
        /// Normalized, top-left origin, upright picture.
        var center: CGPoint
    }

    enum Failure: LocalizedError {
        case unreadable
        var errorDescription: String? { String(localized: "The video could not be read.") }
    }

    /// Positions of the player at `point` from `start` until `end` (file seconds),
    /// until the tracker loses them or `maxDuration` runs out. The first one is the tap.
    static func track(url: URL, at point: CGPoint, from start: Double, until end: Double) async throws -> [Position] {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let upright = CGRect(origin: .zero, size: natural).applying(transform).size
        let aspect = abs(upright.width) / max(abs(upright.height), 1)
        let orientation = PlayerController.orientation(for: transform)

        let reader = try AVAssetReader(asset: asset)
        let stop = min(end, start + maxDuration)
        guard stop > start else { return [Position(time: start, center: point)] }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 6000),
                                       end: CMTime(seconds: stop, preferredTimescale: 6000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
        defer { reader.cancelReading() }

        // Vision boxes are normalized with the origin at the bottom left.
        let height = boxHeight, width = boxHeight * 0.6 / aspect
        let box = CGRect(x: point.x - width / 2, y: 1 - point.y - height / 2, width: width, height: height)
        let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: box))
        request.trackingLevel = .accurate
        let handler = VNSequenceRequestHandler()

        var positions = [Position(time: start, center: point)]
        var isFirst = true
        while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
            guard let image = sample.imageBuffer else { continue }
            let time = sample.presentationTimeStamp.seconds
            try handler.perform([request], on: image, orientation: orientation)
            guard let observation = request.results?.first as? VNDetectedObjectObservation,
                  observation.confidence >= minConfidence else { break }
            request.inputObservation = observation
            if isFirst {
                // The first decoded frame is the tapped one.
                isFirst = false
                continue
            }
            let b = observation.boundingBox
            positions.append(Position(time: time, center: CGPoint(x: b.midX, y: 1 - b.midY)))
        }
        return positions
    }

    /// Spotlight keys in the clip's own time from tracked positions.
    static func keys(from positions: [Position], windowStart: Double, radius: Double) -> [SpotlightKey] {
        positions.map { SpotlightKey(time: $0.time - windowStart, center: $0.center, radius: radius) }
    }
}

/// Spotlight size in video units for a style width (the width picker doubles as size).
nonisolated func spotlightRadius(forWidth width: Double) -> Double {
    switch width {
    case ..<4: 45
    case ..<8: 60
    case ..<12: 80
    default: 100
    }
}
