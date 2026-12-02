import AVFoundation
import Observation
import SwiftData
import UIKit

/// One match being recorded live: source → preview + segment writer, plus
/// clips and markers made on the bench.
@Observable
final class LiveSession: Identifiable {
    let id = UUID()
    enum State: Equatable {
        case starting
        case recording
        case finishing
        case finished
        case failed(String)
    }

    private(set) var state: State = .starting
    /// Recording time of the newest fragment on disk.
    private(set) var flushedDuration: Double = 0
    /// Recording time of the live picture, for the clock in the top bar.
    private(set) var elapsed: Double = 0
    private(set) var clips: [Clip] = []
    /// Markers added on the bench, newest first.
    private(set) var markers: [Marker] = []
    /// The clip made for each marker (by marker id), once its end is on disk.
    private(set) var markerClips: [UUID: Clip] = [:]
    private(set) var lastMarker: (type: MarkerType, time: Double)?
    private(set) var thermalState: ProcessInfo.ThermalState = .nominal
    private(set) var freeSpaceBytes: Int64?
    /// 0–1, or nil when unknown (simulator).
    private(set) var batteryLevel: Float?
    private(set) var isCharging = false
    /// No picture from the camera for a while (interrupted, cable out).
    private(set) var isSourceStalled = false
    var clipLength: ClipLength = .s30

    let match: Match
    let sourceName: String
    @ObservationIgnored let preview = AVSampleBufferDisplayLayer()
    @ObservationIgnored private let source: any VideoSource
    @ObservationIgnored private let writer: SegmentWriter
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var statusTimer: Timer?
    @ObservationIgnored private var flushWaiters: [(Double, CheckedContinuation<Void, Never>)] = []
    @ObservationIgnored private let frameClock = FrameClock()
    @ObservationIgnored private var lastSave = Date.now

    /// Seconds without a video frame before the bench sees a warning.
    static let stallTimeout = 3.0
    /// How often the database is saved while recording.
    static let saveInterval = 10.0
    /// A clip made from a marker runs this long past it (the end of the action).
    static let markerClipAfter = 4.0

    init(source: any VideoSource, title: String, context: ModelContext) {
        self.source = source
        self.context = context
        sourceName = source.displayName
        let relative = "videos/\(UUID().uuidString).mp4"
        writer = SegmentWriter(fileURL: MediaStore.url(for: relative))
        match = Match(title: title, videoPath: relative, duration: 0, source: .live)
        preview.videoGravity = .resizeAspect
    }

    // MARK: Lifecycle

    func start() async {
        match.isLiveRecording = true
        context.insert(match)
        try? context.save()

        writer.onFlush = { [weak self] flushed in
            Task { @MainActor in self?.didFlush(flushed) }
        }
        let writer = self.writer
        let preview = PreviewSink(layer: self.preview)
        let source = self.source
        let frameClock = self.frameClock
        do {
            try await source.start { buffer, kind in
                writer.prepare(expectsAudio: source.hasAudio)
                writer.append(buffer, kind: kind)
                if kind == .video {
                    preview.show(buffer)
                    frameClock.tick()
                }
            }
        } catch {
            if state == .starting { state = .failed(error.localizedDescription) }
            return
        }
        // Stopped while still connecting (a phone that never answered): leave it stopped.
        guard state == .starting else {
            source.stop()
            return
        }
        state = .recording
        UIApplication.shared.isIdleTimerDisabled = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
        refreshStatus()
    }

    /// Stops recording and finalizes the match. Clips stay valid.
    func finish() async {
        guard state != .finishing, state != .finished else { return }
        state = .finishing
        statusTimer?.invalidate()
        source.stop()
        await writer.finish()
        didFlush(writer.flushedDuration)
        match.duration = writer.flushedDuration
        match.isLiveRecording = false
        if let url = match.mediaURL {
            match.thumbnailPath = await MediaStore.makeThumbnail(for: url, at: min(5, match.duration / 2))
        }
        try? context.save()
        UIApplication.shared.isIdleTimerDisabled = false
        UIDevice.current.isBatteryMonitoringEnabled = false
        resumeWaiters(force: true)
        state = .finished
    }

    // MARK: Bench actions

    /// A clip of the last `clipLength` seconds, ending now. Waits (briefly) for
    /// the fragment that contains "now" to reach the disk.
    func makeClip() async -> Clip? {
        let now = currentRecordingTime ?? flushedDuration
        return await makeClip(endingAt: now, timeout: 2.0) { String(localized: "Clip \(FrameMath.timecode($0))") }
    }

    /// A clip of `clipLength` seconds around a marker: it ends a few seconds after it.
    private func makeClip(from marker: Marker) async -> Clip? {
        let name = MarkerCatalog.shared.type(id: marker.kindRaw)?.name ?? marker.name ?? ""
        let time = FrameMath.timecode(marker.time)
        return await makeClip(endingAt: marker.time + Self.markerClipAfter, timeout: Self.markerClipAfter + 2) { _ in
            name.isEmpty ? String(localized: "Clip \(time)") : "\(name) \(time)"
        }
    }

    /// The marker whose clip this is, if any.
    func marker(of clip: Clip) -> Marker? {
        markers.first { markerClips[$0.id]?.id == clip.id }
    }

    /// Deletes a clip; a marker's clip goes with its marker (a mistaken tap).
    func delete(_ clip: Clip) {
        if let marker = marker(of: clip) {
            markers.removeAll { $0.id == marker.id }
            markerClips[marker.id] = nil
            context.delete(marker)
        }
        clips.removeAll { $0.id == clip.id }
        MediaStore.remove(clip.thumbnailPath)
        context.delete(clip)
        try? context.save()
    }

    private func makeClip(endingAt end: Double, timeout: Double, title: (Double) -> String) async -> Clip? {
        let length = clipLength.seconds
        if end > flushedDuration + 0.05, state == .recording {
            await waitForFlush(upTo: end, timeout: timeout)
        }
        guard let window = writer.segmentIndex.clipWindow(length: length, endingAt: end) else { return nil }
        let clip = Clip(
            title: title(window.upperBound),
            match: match,
            videoPath: nil,
            start: window.lowerBound,
            end: window.upperBound
        )
        context.insert(clip)
        match.duration = max(match.duration, flushedDuration)
        try? context.save()
        clips.insert(clip, at: 0)
        Task { await makeThumbnail(for: clip) }
        return clip
    }

    func addMarker(_ type: MarkerType) {
        let time = currentRecordingTime ?? flushedDuration
        let marker = Marker(match: match, time: time, type: type)
        context.insert(marker)
        try? context.save()
        markers.insert(marker, at: 0)
        lastMarker = (type, time)
        // Every marker gets its clip on its own, a few seconds later (the end of the action).
        Task {
            if let clip = await makeClip(from: marker), markers.contains(where: { $0.id == marker.id }) {
                markerClips[marker.id] = clip
            }
        }
    }

    /// Recording time of the live picture right now.
    var currentRecordingTime: Double? {
        writer.recordingTime(at: hostNow())
    }

    // MARK: Internals

    private func didFlush(_ flushed: Double) {
        flushedDuration = flushed
        resumeWaiters(force: false)
        if let error = writer.error, case .recording = state {
            state = .failed(error.localizedDescription)
        }
    }

    private func waitForFlush(upTo time: Double, timeout: Double) async {
        await withCheckedContinuation { continuation in
            flushWaiters.append((time, continuation))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                self?.resumeWaiters(force: true)
            }
        }
    }

    private func resumeWaiters(force: Bool) {
        let ready = flushWaiters.filter { force || $0.0 <= flushedDuration }
        flushWaiters.removeAll { force || $0.0 <= flushedDuration }
        ready.forEach { $0.1.resume() }
    }

    private func refreshStatus() {
        elapsed = currentRecordingTime ?? flushedDuration
        thermalState = ProcessInfo.processInfo.thermalState
        let values = try? MediaStore.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        freeSpaceBytes = values?.volumeAvailableCapacityForImportantUsage
        let device = UIDevice.current
        batteryLevel = device.batteryLevel >= 0 ? device.batteryLevel : nil
        isCharging = device.batteryState == .charging || device.batteryState == .full
        if state == .recording, let since = frameClock.secondsSinceLastFrame() {
            isSourceStalled = since > Self.stallTimeout
        }
        match.duration = flushedDuration
        if Date.now.timeIntervalSince(lastSave) > Self.saveInterval {
            lastSave = .now
            try? context.save()
        }
    }

    private func makeThumbnail(for clip: Clip) async {
        guard let url = match.mediaURL else { return }
        clip.thumbnailPath = await MediaStore.makeThumbnail(for: url, at: clip.start + clip.duration / 2)
        try? context.save()
    }
}

/// When the last video frame arrived; written on the capture queue, read on main.
nonisolated final class FrameClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Double?

    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.withLock { last = now }
    }

    func secondsSinceLastFrame() -> Double? {
        let last = lock.withLock { self.last }
        return last.map { ProcessInfo.processInfo.systemUptime - $0 }
    }
}

/// Feeds live frames to the preview layer from the capture queue.
/// `AVSampleBufferDisplayLayer`'s renderer accepts frames from any thread.
nonisolated final class PreviewSink: @unchecked Sendable {
    private let layer: AVSampleBufferDisplayLayer

    init(layer: AVSampleBufferDisplayLayer) { self.layer = layer }

    /// Shows a frame immediately, ignoring its timestamp.
    func show(_ buffer: CMSampleBuffer) {
        if var first = buffer.sampleAttachments.first {
            first[.displayImmediately] = true
        }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        if renderer.isReadyForMoreMediaData { renderer.enqueue(buffer) }
    }
}

nonisolated extension MarkerKind {
    var label: LocalizedStringResource {
        switch self {
        case .goalFor: "Goal"
        case .goalAgainst: "Goal against"
        case .chance: "Chance"
        case .mistake: "Mistake"
        case .powerPlay: "Power play"
        case .penaltyKill: "Penalty kill"
        }
    }

    var systemImage: String {
        switch self {
        case .goalFor: "plus.circle"
        case .goalAgainst: "minus.circle"
        case .chance: "scope"
        case .mistake: "exclamationmark.triangle"
        case .powerPlay: "arrow.up.forward"
        case .penaltyKill: "shield"
        }
    }
}
