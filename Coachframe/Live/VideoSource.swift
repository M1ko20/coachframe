import AVFoundation
import CoreMedia

nonisolated enum MediaKind: Sendable {
    case video, audio
}

/// Receives media from a source. Called on the source's own queue, never the main thread.
typealias SampleHandler = @Sendable (CMSampleBuffer, MediaKind) -> Void

/// A live picture (and sound) for the live mode: the iPad camera, a USB-C
/// camera, a file played back as if live, and later an IP camera (RTSP).
///
/// Sample timestamps must be on the host clock (`CMClockGetHostTimeClock`) so
/// "now" means the same thing for every source.
nonisolated protocol VideoSource: AnyObject, Sendable {
    var displayName: String { get }
    /// Whether audio samples will be delivered. Valid from the first sample on.
    var hasAudio: Bool { get }
    func start(_ handler: @escaping SampleHandler) async throws
    func stop()
}

nonisolated enum VideoSourceError: LocalizedError {
    case cameraAccessDenied
    case noCamera
    case cannotRead(String)

    var errorDescription: String? {
        switch self {
        case .cameraAccessDenied: String(localized: "Camera access is off. Turn it on in Settings › Coachframe.")
        case .noCamera: String(localized: "No camera found.")
        case .cannotRead(let reason): reason
        }
    }
}

/// Host-clock "now", the time base all sources stamp samples with.
nonisolated func hostNow() -> CMTime {
    CMClockGetTime(CMClockGetHostTimeClock())
}

/// A copy of `buffer` with every timestamp moved by `offset`.
nonisolated func retimed(_ buffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
    var count: CMItemCount = 0
    CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
    var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(count, 1))
    CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
    for i in timing.indices {
        if timing[i].presentationTimeStamp.isValid {
            timing[i].presentationTimeStamp = CMTimeAdd(timing[i].presentationTimeStamp, offset)
        }
        if timing[i].decodeTimeStamp.isValid {
            timing[i].decodeTimeStamp = CMTimeAdd(timing[i].decodeTimeStamp, offset)
        }
    }
    var out: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: count,
                                          sampleTimingArray: &timing, sampleBufferOut: &out)
    return out
}
