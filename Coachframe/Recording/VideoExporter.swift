import AVFoundation
import CoreImage

/// Writes videos for players: MP4 that plays everywhere (WhatsApp, Messenger…).
nonisolated enum VideoExporter {
    enum Failure: LocalizedError {
        case cannotExport

        var errorDescription: String? { String(localized: "The video could not be exported.") }
    }

    /// Exports `window` of the video (all of it when nil) with `annotations`
    /// burned in. Without drawings the video is copied without re-encoding.
    static func export(_ url: URL, window: ClosedRange<Double>?, annotations: [Annotation], to output: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: url)
        let preset = annotations.isEmpty ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.cannotExport }
        session.outputURL = output
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        if let window {
            session.timeRange = CMTimeRange(start: CMTime(seconds: window.lowerBound, preferredTimescale: 600),
                                            end: CMTime(seconds: window.upperBound, preferredTimescale: 600))
        }
        if !annotations.isEmpty {
            session.videoComposition = try await composition(for: asset, annotations: annotations,
                                                             windowStart: window?.lowerBound ?? 0)
        }
        try await run(session, progress: progress)
    }

    /// Joins parts of one video into a single MP4 without re-encoding (highlight reels).
    static func exportReel(_ url: URL, parts: [ClosedRange<Double>], to output: URL,
                           progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: url)
        let composition = AVMutableComposition()
        let tracks = try await asset.load(.tracks)
        var cursor = CMTime.zero
        var pairs: [(AVAssetTrack, AVMutableCompositionTrack)] = []
        for track in tracks where track.mediaType == .video || track.mediaType == .audio {
            guard let target = composition.addMutableTrack(withMediaType: track.mediaType,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            if track.mediaType == .video { target.preferredTransform = try await track.load(.preferredTransform) }
            pairs.append((track, target))
        }
        for part in parts {
            let range = CMTimeRange(start: CMTime(seconds: part.lowerBound, preferredTimescale: 600),
                                    end: CMTime(seconds: part.upperBound, preferredTimescale: 600))
            for (source, target) in pairs {
                try target.insertTimeRange(range, of: source, at: cursor)
            }
            cursor = cursor + range.duration
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure.cannotExport
        }
        session.outputURL = output
        session.outputFileType = .mp4
        try await run(session, progress: progress)
    }

    private static func run(_ session: AVAssetExportSession, progress: @escaping @Sendable (Double) -> Void) async throws {
        let box = SessionBox(session: session)
        let poll = Task {
            while !Task.isCancelled {
                progress(Double(box.session.progress))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            box.session.exportAsynchronously { continuation.resume() }
        }
        poll.cancel()
        if let error = session.error { throw error }
        guard session.status == .completed else { throw Failure.cannotExport }
        progress(1)
    }

    /// Draws the annotations over every frame. Still drawings are rendered once;
    /// spotlights follow their player, so they are drawn per frame.
    private static func composition(for asset: AVAsset, annotations: [Annotation],
                                    windowStart: Double) async throws -> AVVideoComposition {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.cannotExport }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let rotated = CGRect(origin: .zero, size: natural).applying(transform).size
        let size = CGSize(width: abs(rotated.width), height: abs(rotated.height))
        let still = annotations.filter { if case .spotlight = $0.shape { false } else { true } }
        let moving = annotations.filter { if case .spotlight = $0.shape { true } else { false } }
        guard let stillImage = AnnotationRenderer.image(of: still, size: size) else { throw Failure.cannotExport }
        let overlay = CIImage(cgImage: stillImage)
        nonisolated(unsafe) let source = asset
        let composition = try await AVMutableVideoComposition.videoComposition(with: source) { request in
            let source = request.sourceImage
            let origin = CGAffineTransform(translationX: source.extent.minX, y: source.extent.minY)
            var picture = source
            if !moving.isEmpty {
                // Composition time is the file's; drawings use the clip's own time.
                let time = request.compositionTime.seconds - windowStart
                if let lights = AnnotationRenderer.image(of: moving.frozen(at: time), size: size) {
                    picture = CIImage(cgImage: lights).transformed(by: origin).composited(over: picture)
                }
            }
            picture = overlay.transformed(by: origin).composited(over: picture)
            request.finish(with: picture.cropped(to: source.extent), context: nil)
        }
        return composition
    }
}

/// The export session is only touched for progress and start; safe to pass around.
private nonisolated final class SessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(session: AVAssetExportSession) { self.session = session }
}

extension AnnotationRenderer {
    /// The annotations on a transparent image of `size` (pixels).
    nonisolated static func image(of annotations: [Annotation], size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(annotations, in: ctx, space: VideoSpace(size: CGSize(width: width, height: height)))
        return ctx.makeImage()
    }
}
