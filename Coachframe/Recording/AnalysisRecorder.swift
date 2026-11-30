import AVFoundation
import CoreImage
import Observation
import UIKit

/// Records an analysis: what the coach sees (the video frame and the
/// drawings, no app UI) and their voice, in real time, to an MP4. Pausing,
/// stepping, seeking and drawing during the recording all end up in it.
@Observable
final class AnalysisRecorder {
    enum Phase: Equatable { case idle, starting, recording, finishing }

    private(set) var phase: Phase = .idle
    private(set) var startedAt: Date?
    /// False when microphone access is off: the recording has no sound.
    private(set) var hasVoice = false

    @ObservationIgnored private var engine: RecordingEngine?
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var frame: () -> CIImage? = { nil }
    @ObservationIgnored private var overlay: () -> [Annotation] = { [] }

    var isRecording: Bool { phase == .recording }

    /// `frame` returns the current video frame, `overlay` the drawings on screen.
    func start(videoSize: CGSize, frame: @escaping () -> CIImage?, overlay: @escaping () -> [Annotation]) async throws {
        guard phase == .idle else { return }
        phase = .starting
        let micAllowed = await AVCaptureDevice.requestAccess(for: .audio)
        let url = FileManager.default.temporaryDirectory.appending(path: "analysis-\(UUID().uuidString).mp4")
        do {
            let engine = try RecordingEngine(url: url, size: Self.outputSize(for: videoSize), withVoice: micAllowed)
            await engine.startAudio()
            self.engine = engine
            self.frame = frame
            self.overlay = overlay
            hasVoice = engine.hasVoice
            let link = CADisplayLink(target: DisplayLinkTarget { [weak self] in self?.tick() },
                                     selector: #selector(DisplayLinkTarget.fire))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            displayLink = link
            UIApplication.shared.isIdleTimerDisabled = true
            startedAt = .now
            phase = .recording
        } catch {
            phase = .idle
            throw error
        }
    }

    /// Stops and returns the finished file (in the temporary directory).
    func stop() async throws -> URL {
        guard phase == .recording, let engine else { throw RecordingEngine.Failure.notRecording }
        phase = .finishing
        displayLink?.invalidate()
        displayLink = nil
        UIApplication.shared.isIdleTimerDisabled = false
        defer {
            self.engine = nil
            startedAt = nil
            phase = .idle
        }
        return try await engine.finish()
    }

    private func tick() {
        guard phase == .recording, let engine else { return }
        engine.append(frame(), annotations: overlay(), at: engine.now())
    }

    /// The video size scaled to fit 1920 px on the long side, even numbers (H.264).
    nonisolated static func outputSize(for video: CGSize) -> CGSize {
        guard video.width > 0, video.height > 0 else { return CGSize(width: 1920, height: 1080) }
        let scale = min(1, 1920 / max(video.width, video.height))
        return CGSize(width: (video.width * scale / 2).rounded() * 2, height: (video.height * scale / 2).rounded() * 2)
    }
}

/// `CADisplayLink` needs an Objective-C target.
private final class DisplayLinkTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}

/// The writer side of the recorder. All writing happens on `queue`.
nonisolated final class RecordingEngine: NSObject, @unchecked Sendable {
    enum Failure: LocalizedError {
        case notRecording, cannotStart, empty

        var errorDescription: String? {
            switch self {
            case .notRecording, .empty: String(localized: "Nothing was recorded.")
            case .cannotStart: String(localized: "The recording could not start.")
            }
        }
    }

    let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let audio = AVAudioEngine()
    private let micFormat: AVAudioFormat?
    private let queue = DispatchQueue(label: "cz.mikolas.coachframe.analysis", qos: .userInitiated)
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private var started = false
    private var finished = false
    private var startTime = CMTime.invalid
    private var lastVideoTime = CMTime.invalid

    var hasVoice: Bool { audioInput != nil }

    /// `voiceFormat` replaces the microphone (tests feed `appendVoice` themselves).
    init(url: URL, size: CGSize, withVoice: Bool, voiceFormat: AVAudioFormat? = nil) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let width = Int(size.width), height = Int(size.height)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(Double(width * height) * 30 * 0.14),
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        var micFormat: AVAudioFormat?
        if let voiceFormat {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: Int(voiceFormat.channelCount),
                AVSampleRateKey: voiceFormat.sampleRate,
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audioInput = input
        } else if withVoice {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try? session.setActive(true)
            let format = audio.inputNode.outputFormat(forBus: 0)
            if format.channelCount > 0, format.sampleRate > 0 {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: min(2, Int(format.channelCount)),
                    AVSampleRateKey: format.sampleRate,
                    AVEncoderBitRateKey: 128_000,
                ])
                input.expectsMediaDataInRealTime = true
                if writer.canAdd(input) {
                    writer.add(input)
                    audioInput = input
                    micFormat = format
                }
            }
        }
        self.audioInput = audioInput
        self.micFormat = micFormat
        super.init()
        guard writer.startWriting() else { throw writer.error ?? Failure.cannotStart }
    }

    /// Picture and voice both use the host clock.
    func now() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func startAudio() async {
        guard let micFormat else { return }
        audio.inputNode.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { [weak self] buffer, time in
            let pts = time.isHostTimeValid
                ? CMClockMakeHostTimeFromSystemUnits(time.hostTime)
                : CMClockGetTime(CMClockGetHostTimeClock())
            self?.appendVoice(buffer, at: pts)
        }
        // A route change (headphones, AirPods, the player starting) stops the engine; start it again.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: audio, queue: nil) { [weak self] _ in
            try? self?.audio.start()
        }
        do {
            try audio.start()
        } catch {
            audio.inputNode.removeTap(onBus: 0)
        }
    }

    /// Microphone audio taken at host time `time`.
    func appendVoice(_ buffer: AVAudioPCMBuffer, at time: CMTime) {
        guard let made = Self.sampleBuffer(from: buffer, at: time) else { return }
        nonisolated(unsafe) let sample = made
        queue.async { self.appendAudio(sample) }
    }

    private func appendAudio(_ sample: CMSampleBuffer) {
        guard started, !finished, let audioInput, audioInput.isReadyForMoreMediaData,
              sample.presentationTimeStamp >= startTime else { return }
        audioInput.append(sample)
    }

    /// Wraps microphone PCM in a sample buffer the writer accepts.
    private static func sampleBuffer(from buffer: AVAudioPCMBuffer, at time: CMTime) -> CMSampleBuffer? {
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: buffer.format.streamDescription, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                                   refcon: nil, formatDescription: format, sampleCount: CMItemCount(buffer.frameLength),
                                   sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
                                   sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        guard CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                             flags: 0, bufferList: buffer.audioBufferList) == noErr else { return nil }
        return sample
    }

    func append(_ image: CIImage?, annotations: [Annotation], at time: CMTime) {
        queue.async { [self] in
            guard !finished, videoInput.isReadyForMoreMediaData else { return }
            if !started {
                writer.startSession(atSourceTime: time)
                startTime = time
                started = true
            }
            guard !lastVideoTime.isValid || time > lastVideoTime,
                  let pool = adaptor.pixelBufferPool else { return }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { return }
            render(image, annotations: annotations, into: buffer)
            if adaptor.append(buffer, withPresentationTime: time) { lastVideoTime = time }
        }
    }

    private func render(_ image: CIImage?, annotations: [Annotation], into buffer: CVPixelBuffer) {
        let width = CGFloat(CVPixelBufferGetWidth(buffer)), height = CGFloat(CVPixelBufferGetHeight(buffer))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var picture = CIImage(color: .black).cropped(to: bounds)
        if let image {
            let extent = image.extent
            let scale = min(width / extent.width, height / extent.height)
            let fitted = image
                .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: (width - extent.width * scale) / 2,
                                                   y: (height - extent.height * scale) / 2))
            picture = fitted.composited(over: picture)
        }
        ciContext.render(picture, to: buffer, bounds: bounds, colorSpace: colorSpace)

        guard !annotations.isEmpty else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(width), height: Int(height), bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        // The renderer works top-down like UIKit.
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw(annotations, in: ctx, space: VideoSpace(size: bounds.size))
    }

    func finish() async throws -> URL {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                finished = true
                continuation.resume()
            }
        }
        if micFormat != nil {
            audio.stop()
            audio.inputNode.removeTap(onBus: 0)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
        }
        guard started, lastVideoTime.isValid else {
            writer.cancelWriting()
            throw Failure.empty
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        writer.endSession(atSourceTime: lastVideoTime)
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? Failure.empty }
        return url
    }
}
