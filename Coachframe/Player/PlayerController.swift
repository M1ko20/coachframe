import AVFoundation
import Combine
import CoreImage
import ImageIO
import Observation

/// Wraps `AVPlayer` for the analysis workspace.
///
/// The playhead position deliberately does not go through Observation: views
/// that show it (timeline, scrubber, timecode) subscribe with `subscribeTime`
/// and update UIKit views directly, so playback causes no SwiftUI re-renders.
@Observable
final class PlayerController {
    let player = AVPlayer()

    private(set) var isReady = false
    private(set) var isPlaying = false
    private(set) var duration: Double = 0
    /// Nominal frame rate of the video track (falls back to 30).
    private(set) var fps: Double = 30
    /// Display size of the video, rotation applied.
    private(set) var naturalSize: CGSize = .zero
    private(set) var rate: Float = 1
    /// A–B loop; playback jumps back to `lowerBound` when it reaches `upperBound`.
    var loopRange: ClosedRange<Double>?
    private(set) var loadError: String?

    @ObservationIgnored private var subscribers: [UUID: (Double) -> Void] = [:]
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var pendingSeek: Double?
    /// Where the playhead is going: the pending/in-flight seek target, if any.
    @ObservationIgnored private var seekTarget: Double?
    /// Restricts playback to part of the item (clips inside a longer file).
    @ObservationIgnored private(set) var window: ClosedRange<Double>?
    /// How the decoded frames must be turned to look upright.
    @ObservationIgnored private var orientation: CGImagePropertyOrientation = .up
    @ObservationIgnored private var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private var lastFrame: CVPixelBuffer?

    init() {
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false

        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.isPlaying = status != .paused
            }
            .store(in: &cancellables)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 60),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handleTick(time.finiteSeconds)
            }
        }
    }

    // MARK: Loading

    /// Loads a file. `window` limits the playable range (seconds in the file).
    func load(url: URL, window: ClosedRange<Double>? = nil) async {
        isReady = false
        loadError = nil
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        do {
            let (assetDuration, tracks) = try await asset.load(.duration, .tracks)
            var size = CGSize(width: 16, height: 9)
            var frameRate: Float = 30
            if let track = tracks.first(where: { $0.mediaType == .video }) {
                let (natural, transform, nominal) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
                let rotated = CGRect(origin: .zero, size: natural).applying(transform).size
                size = CGSize(width: abs(rotated.width), height: abs(rotated.height))
                if nominal > 0 { frameRate = nominal }
                orientation = Self.orientation(for: transform)
            }
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 2
            player.replaceCurrentItem(with: item)

            self.window = window
            let total = assetDuration.finiteSeconds
            duration = window.map { $0.upperBound - $0.lowerBound } ?? total
            if let window {
                item.forwardPlaybackEndTime = CMTime(seconds: window.upperBound, preferredTimescale: 600)
                await player.seek(to: CMTime(seconds: window.lowerBound, preferredTimescale: 600),
                                  toleranceBefore: .zero, toleranceAfter: .zero)
            }
            naturalSize = size
            fps = Double(frameRate)
            isReady = true
            publish(0)
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Time

    /// Current playhead in seconds from the start of the playable window.
    var currentTime: Double {
        if let seekTarget { return seekTarget }
        return toLocal(player.currentTime().finiteSeconds)
    }

    var currentFrame: Int { FrameMath.frameIndex(at: currentTime, fps: fps) }

    /// Calls `handler` with the playhead position on every change. Keep the
    /// returned token alive; dropping it ends the subscription.
    func subscribeTime(_ handler: @escaping (Double) -> Void) -> TimeSubscription {
        let id = UUID()
        subscribers[id] = handler
        handler(currentTime)
        return TimeSubscription { [weak self] in self?.subscribers[id] = nil }
    }

    private func publish(_ time: Double) {
        for handler in subscribers.values { handler(time) }
    }

    private func handleTick(_ fileSeconds: Double) {
        guard seekTarget == nil else { return }
        let local = toLocal(fileSeconds)
        if let loop = loopRange, isPlaying, local >= loop.upperBound {
            seek(to: loop.lowerBound)
            return
        }
        publish(local)
    }

    private func toLocal(_ fileSeconds: Double) -> Double {
        FrameMath.clamp(fileSeconds - (window?.lowerBound ?? 0), duration: duration)
    }

    private func toFile(_ local: Double) -> Double {
        local + (window?.lowerBound ?? 0)
    }

    // MARK: Transport

    func play() {
        guard isReady else { return }
        if currentTime >= duration - 0.05 { seek(to: loopRange?.lowerBound ?? 0) }
        player.playImmediately(atRate: rate)
    }

    func pause() { player.pause() }

    func togglePlay() { isPlaying ? pause() : play() }

    func setRate(_ newRate: Float) {
        rate = newRate
        if isPlaying { player.rate = newRate }
    }

    /// Seeks frame-accurately. While a seek is in flight only the latest
    /// requested position is kept, so dragging stays responsive.
    func seek(to seconds: Double) {
        let target = FrameMath.clamp(seconds, duration: duration)
        seekTarget = target
        publish(target)
        if isSeeking {
            pendingSeek = target
            return
        }
        performSeek(target)
    }

    func seek(by delta: Double) { seek(to: currentTime + delta) }

    /// Pauses and moves by whole frames.
    func step(frames: Int) {
        pause()
        let frame = FrameMath.frameIndex(at: currentTime, fps: fps) + frames
        let maxFrame = max(0, FrameMath.frameIndex(at: duration, fps: fps) - 1)
        seek(to: FrameMath.seekTime(forFrame: min(max(0, frame), maxFrame), fps: fps))
    }

    private func performSeek(_ target: Double) {
        isSeeking = true
        let time = CMTime(seconds: toFile(target), preferredTimescale: 6000)
        Task { [weak self] in
            guard let self else { return }
            _ = await self.player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            self.isSeeking = false
            if let next = self.pendingSeek {
                self.pendingSeek = nil
                self.performSeek(next)
            } else {
                self.seekTarget = nil
                self.publish(self.currentTime)
            }
        }
    }

    // MARK: Frames (analysis recording)

    /// Starts copying decoded frames so `currentFrameImage()` works.
    func beginFrameCapture() {
        guard videoOutput == nil, let item = player.currentItem else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        ])
        item.add(output)
        videoOutput = output
        // A paused player decodes nothing new; a seek in place delivers the current frame.
        if !isPlaying { seek(to: currentTime) }
    }

    func endFrameCapture() {
        if let videoOutput { player.currentItem?.remove(videoOutput) }
        videoOutput = nil
        lastFrame = nil
    }

    /// The frame on screen, upright. Keeps the last one while paused.
    func currentFrameImage() -> CIImage? {
        guard let videoOutput, let item = player.currentItem else { return nil }
        let time = item.currentTime()
        if videoOutput.hasNewPixelBuffer(forItemTime: time),
           let buffer = videoOutput.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            lastFrame = buffer
        }
        return lastFrame.map { CIImage(cvPixelBuffer: $0).oriented(orientation) }
    }

    nonisolated static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (t.a, t.b, t.c, t.d) {
        case (0, 1, -1, 0): .right
        case (0, -1, 1, 0): .left
        case (-1, 0, 0, -1): .down
        default: .up
        }
    }

    func tearDown() {
        endFrameCapture()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        subscribers.removeAll()
        player.replaceCurrentItem(with: nil)
    }
}

/// Ends a time subscription when cancelled or released.
final class TimeSubscription {
    private var onCancel: (@MainActor @Sendable () -> Void)?

    init(_ onCancel: @escaping @MainActor @Sendable () -> Void) { self.onCancel = onCancel }

    func cancel() {
        onCancel?()
        onCancel = nil
    }

    deinit {
        guard let onCancel else { return }
        Task { @MainActor in onCancel() }
    }
}
