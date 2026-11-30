import AVFoundation

/// Plays a video file as if it were a live camera, in real time and looping.
/// Used in the simulator (no camera) and for trying the live mode without one.
nonisolated final class FileVideoSource: VideoSource, @unchecked Sendable {
    let displayName: String
    private let url: URL
    private let queue = DispatchQueue(label: "cz.mikolas.coachframe.filesource", qos: .userInitiated)
    private let lock = NSLock()
    private var running = false
    private(set) var hasAudio = false

    init(url: URL) {
        self.url = url
        displayName = url.deletingPathExtension().lastPathComponent
    }

    func start(_ handler: @escaping SampleHandler) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.load(.tracks)
        guard tracks.contains(where: { $0.mediaType == .video }) else {
            throw VideoSourceError.cannotRead(String(localized: "The file has no video."))
        }
        hasAudio = tracks.contains { $0.mediaType == .audio }
        lock.withLock { running = true }
        // Tracks are only read on `queue` from here on.
        nonisolated(unsafe) let loaded = tracks
        queue.async { [self] in pump(asset: asset, tracks: loaded, handler: handler) }
    }

    func stop() {
        lock.withLock { running = false }
    }

    private var isRunning: Bool { lock.withLock { running } }

    /// Reads the file over and over, stamping samples with the host clock so
    /// they look like a camera feed that started now.
    private func pump(asset: AVURLAsset, tracks: [AVAssetTrack], handler: SampleHandler) {
        let startHost = hostNow()
        var loopOffset = CMTime.zero // file time already played in earlier loops

        while isRunning {
            guard let reader = try? AVAssetReader(asset: asset) else { return }
            var outputs: [(AVAssetReaderTrackOutput, MediaKind)] = []
            if let video = tracks.first(where: { $0.mediaType == .video }) {
                let output = AVAssetReaderTrackOutput(track: video, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                    // Like camera frames: GPU-shareable, so the preview layer can show them.
                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                ])
                output.alwaysCopiesSampleData = false
                reader.add(output)
                outputs.append((output, .video))
            }
            if let audio = tracks.first(where: { $0.mediaType == .audio }) {
                let output = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
                reader.add(output)
                outputs.append((output, .audio))
            }
            guard reader.startReading() else { return }

            var pending: [MediaKind: CMSampleBuffer] = [:]
            var loopEnd = loopOffset
            while isRunning {
                for (output, kind) in outputs where pending[kind] == nil {
                    if let next = output.copyNextSampleBuffer() { pending[kind] = next }
                }
                // Deliver the earliest pending sample next, so audio and video stay interleaved.
                guard let (kind, buffer) = pending.min(by: {
                    $0.value.presentationTimeStamp < $1.value.presentationTimeStamp
                }) else { break }
                pending[kind] = nil

                let fileTime = CMTimeAdd(buffer.presentationTimeStamp, loopOffset)
                loopEnd = max(loopEnd, CMTimeAdd(fileTime, buffer.duration.isValid ? buffer.duration : .zero))
                let due = CMTimeAdd(startHost, fileTime)
                let wait = CMTimeSubtract(due, hostNow()).seconds
                if wait > 0.002 { Thread.sleep(forTimeInterval: wait) }
                if let stamped = retimed(buffer, by: CMTimeSubtract(due, buffer.presentationTimeStamp)) {
                    handler(stamped, kind)
                }
            }
            reader.cancelReading()
            // Small gap so the next loop never overlaps the last frame.
            loopOffset = CMTimeAdd(loopEnd, CMTime(value: 1, timescale: 30))
        }
    }
}
