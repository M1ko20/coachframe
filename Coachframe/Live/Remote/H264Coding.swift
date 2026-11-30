import AVFoundation
import VideoToolbox

/// Encodes camera frames to H.264 for sending: no B-frames, a keyframe every
/// second (one per recording fragment on the iPad), real-time rate control.
nonisolated final class H264Encoder: @unchecked Sendable {
    private var session: VTCompressionSession?
    private let lock = NSLock()
    private var forceKeyframe = false
    private let output: @Sendable (CameraPacket) -> Void

    static let bitRate = 6_000_000

    init(output: @escaping @Sendable (CameraPacket) -> Void) {
        self.output = output
    }

    /// The next frame becomes a keyframe (a receiver just joined).
    func requestKeyframe() {
        lock.withLock { forceKeyframe = true }
    }

    func encode(_ sample: CMSampleBuffer) {
        guard let image = sample.imageBuffer else { return }
        if session == nil { makeSession(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image)) }
        guard let session else { return }
        let force = lock.withLock { () -> Bool in
            defer { forceKeyframe = false }
            return forceKeyframe
        }
        let properties = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(session, imageBuffer: image, presentationTimeStamp: sample.presentationTimeStamp,
                                        duration: .invalid, frameProperties: properties, infoFlagsOut: nil) { [output] status, _, encoded in
            guard status == noErr, let encoded, let packet = Self.packet(from: encoded) else { return }
            output(packet)
        }
    }

    func stop() {
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        session = nil
    }

    private func makeSession(width: Int, height: Int) {
        var created: VTCompressionSession?
        VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                   encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                   outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        guard let created else { return }
        let settings: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_AverageBitRate: Self.bitRate,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 1,
            kVTCompressionPropertyKey_ExpectedFrameRate: 30,
        ]
        for (key, value) in settings { VTSessionSetProperty(created, key: key, value: value as CFTypeRef) }
        VTCompressionSessionPrepareToEncodeFrames(created)
        session = created
    }

    static func packet(from sample: CMSampleBuffer) -> CameraPacket? {
        guard let block = sample.dataBuffer, let format = sample.formatDescription else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                          dataPointerOut: &pointer) == noErr, let pointer else { return nil }
        let payload = Data(bytes: pointer, count: length)
        var sets: [Data] = []
        if !notSync {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
            for index in 0..<count {
                var setPointer: UnsafePointer<UInt8>?
                var setSize = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &setPointer,
                                                                   parameterSetSizeOut: &setSize, parameterSetCountOut: nil,
                                                                   nalUnitHeaderLengthOut: nil)
                if let setPointer { sets.append(Data(bytes: setPointer, count: setSize)) }
            }
        }
        let time = sample.presentationTimeStamp.convertScale(1_000_000_000, method: .default).value
        return CameraPacket(time: time, isKeyframe: !notSync, parameterSets: sets, payload: payload)
    }
}

/// Turns received packets back into compressed sample buffers on the iPad's clock.
nonisolated struct H264Depacketizer {
    private var format: CMVideoFormatDescription?
    /// Receiver host time minus sender host time, fixed at the first frame.
    private var offset: CMTime?
    private var waitingForKeyframe = true

    /// Call after a reconnect: frames are dropped until the next keyframe.
    mutating func resync() { waitingForKeyframe = true }

    mutating func sample(from packet: CameraPacket, now: CMTime) -> CMSampleBuffer? {
        if packet.isKeyframe, packet.parameterSets.count >= 2 {
            var made: CMVideoFormatDescription?
            let sets = packet.parameterSets
            let status = sets[0].withUnsafeBytes { sps in
                sets[1].withUnsafeBytes { pps in
                    let pointers = [sps.bindMemory(to: UInt8.self).baseAddress!, pps.bindMemory(to: UInt8.self).baseAddress!]
                    let sizes = [sets[0].count, sets[1].count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: nil, parameterSetCount: 2, parameterSetPointers: pointers,
                        parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &made)
                }
            }
            if status == noErr, let made { format = made }
            waitingForKeyframe = false
        }
        guard !waitingForKeyframe, let format, !packet.payload.isEmpty else { return nil }

        let senderTime = CMTime(value: packet.time, timescale: 1_000_000_000)
        if offset == nil { offset = CMTimeSubtract(now, senderTime) }
        let time = CMTimeAdd(senderTime, offset!)

        var block: CMBlockBuffer?
        let length = packet.payload.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: length,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = packet.payload.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard copied == noErr else { return nil }

        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: time,
                                        decodeTimeStamp: .invalid)
        var size = length
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        // The writer cuts recording fragments at keyframes, so it must know which frames are not.
        if !packet.isKeyframe, var attachments = sample.sampleAttachments.first {
            attachments[.notSync] = true
        }
        return sample
    }
}
