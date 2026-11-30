import AVFoundation
import UniformTypeIdentifiers

/// Encodes the live feed into a fragmented MP4 with ~1 s fragments, appended
/// to one file as they are produced.
///
/// - The whole match is that file. Every fragment on disk is playable, so a
///   crash or a dead battery loses at most the last second.
/// - A clip is a time window into the file: no copying or re-encoding, so it
///   can be played straight away while recording continues.
///
/// Recording time starts at 0 with the first video frame. Thread-safe: samples
/// arrive on the source's queue, segments on the writer's.
nonisolated final class SegmentWriter: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    struct Settings: Sendable {
        var segmentInterval: Double = 1
        var videoBitRate = 8_000_000
        var frameRate = 30
    }

    let fileURL: URL
    private let settings: Settings
    private let lock = NSLock()

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var file: FileHandle?
    private var firstPTS: CMTime?
    private var index = SegmentIndex()
    private var failed: Error?
    private var finished = false
    private var expectsAudio = true

    /// Called on an arbitrary queue whenever a fragment reaches the disk.
    var onFlush: (@Sendable (Double) -> Void)?

    init(fileURL: URL, settings: Settings = Settings()) {
        self.fileURL = fileURL
        self.settings = settings
    }

    var flushedDuration: Double { lock.withLock { index.flushedDuration } }
    var segmentIndex: SegmentIndex { lock.withLock { index } }
    var error: Error? { lock.withLock { failed } }

    /// Host time of the first video frame, i.e. recording time 0.
    var recordingStartHostTime: CMTime? { lock.withLock { firstPTS } }

    /// Recording time for a host-clock time.
    func recordingTime(at host: CMTime) -> Double? {
        lock.withLock { firstPTS.map { CMTimeSubtract(host, $0).seconds } }
    }

    // MARK: Input

    /// Whether to add an audio track. Must match the source: the writer holds
    /// fragments back until every track has data, so an audio track that never
    /// gets samples would stop the recording reaching the disk.
    /// Takes effect only before the first video frame.
    func prepare(expectsAudio: Bool) {
        lock.withLock { if writer == nil { self.expectsAudio = expectsAudio } }
    }

    func append(_ buffer: CMSampleBuffer, kind: MediaKind) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, failed == nil else { return }

        if writer == nil {
            // Wait for a video frame: it gives the dimensions and defines time 0.
            guard kind == .video, let format = buffer.formatDescription else { return }
            do {
                // Already-encoded H.264 (a phone camera) is written as it is.
                try startWriter(dimensions: CMVideoFormatDescriptionGetDimensions(format),
                                passthrough: buffer.imageBuffer == nil ? format : nil)
            } catch {
                failed = error
                return
            }
            firstPTS = buffer.presentationTimeStamp
        }
        guard let firstPTS, let writer, writer.status == .writing else {
            if let writer, writer.status == .failed { failed = writer.error }
            return
        }
        guard let shifted = retimed(buffer, by: CMTimeMultiply(firstPTS, multiplier: -1)),
              shifted.presentationTimeStamp >= .zero else { return }

        let input = kind == .video ? videoInput : audioInput // nil for audio when it is off
        // Real-time input: if the encoder is behind, dropping a frame beats blocking the camera.
        guard let input, input.isReadyForMoreMediaData else { return }
        if !input.append(shifted), writer.status == .failed {
            failed = writer.error
        }
    }

    private func startWriter(dimensions: CMVideoDimensions, passthrough: CMFormatDescription?) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        file = try FileHandle(forWritingTo: fileURL)

        let writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: settings.segmentInterval, preferredTimescale: 600)
        writer.initialSegmentStartTime = .zero
        writer.delegate = self

        let video = passthrough.map { AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: $0) }
            ?? AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(dimensions.width),
            AVVideoHeightKey: Int(dimensions.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: settings.videoBitRate,
                AVVideoExpectedSourceFrameRateKey: settings.frameRate,
                // A keyframe every segment so every fragment starts cleanly.
                AVVideoMaxKeyFrameIntervalDurationKey: settings.segmentInterval,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        video.expectsMediaDataInRealTime = true

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Mono
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            AVEncoderBitRateKey: 96_000,
        ])
        audio.expectsMediaDataInRealTime = true

        guard writer.canAdd(video) else { throw VideoSourceError.cannotRead("Cannot encode video") }
        writer.add(video)
        if expectsAudio, writer.canAdd(audio) {
            writer.add(audio)
            audioInput = audio
        }
        guard writer.startWriting() else { throw writer.error ?? VideoSourceError.cannotRead("Cannot start writing") }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        videoInput = video
    }

    // MARK: Output

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                     segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        let flushed: Double = lock.withLock {
            guard let file else { return index.flushedDuration }
            do {
                try file.write(contentsOf: segmentData)
                try file.synchronize()
            } catch {
                failed = error
                return index.flushedDuration
            }
            switch segmentType {
            case .initialization:
                index.initByteCount = segmentData.count
            case .separable:
                let report = segmentReport?.trackReports.first { $0.mediaType == .video }
                    ?? segmentReport?.trackReports.first
                let start = report?.earliestPresentationTimeStamp.seconds ?? index.flushedDuration
                let duration = report?.duration.seconds ?? settings.segmentInterval
                index.append(start: start, duration: duration, byteCount: segmentData.count)
            @unknown default:
                break
            }
            return index.flushedDuration
        }
        onFlush?(flushed)
    }

    /// Flushes the last fragment and closes the file.
    func finish() async {
        let writer: AVAssetWriter? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            videoInput?.markAsFinished()
            audioInput?.markAsFinished()
            return self.writer
        }
        if let writer, writer.status == .writing {
            await writer.finishWriting()
        }
        lock.withLock {
            try? file?.close()
            file = nil
        }
    }
}
