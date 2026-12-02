import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Coachframe

struct SegmentIndexTests {
    private func index(segments: Int, length: Double = 1) -> SegmentIndex {
        var index = SegmentIndex()
        index.initByteCount = 100
        for i in 0..<segments {
            index.append(start: Double(i) * length, duration: length, byteCount: 1000)
        }
        return index
    }

    @Test func tracksFlushedDurationAndOffsets() {
        let index = index(segments: 3)
        #expect(index.flushedDuration == 3)
        #expect(index.segments.map(\.byteOffset) == [100, 1100, 2100])
    }

    @Test func clipWindowEndsAtFlushedTime() {
        let index = index(segments: 90)
        #expect(index.clipWindow(length: 30) == 60...90)
        // Asking for a later end than is on disk clamps to what is on disk.
        #expect(index.clipWindow(length: 30, endingAt: 95) == 60...90)
        #expect(index.clipWindow(length: 30, endingAt: 45) == 15...45)
    }

    @Test func clipWindowEarlyInTheMatchStartsAtZero() {
        #expect(index(segments: 12).clipWindow(length: 30) == 0...12)
        #expect(SegmentIndex().clipWindow(length: 30) == nil)
    }

    @Test func survivesMissingTiming() {
        var index = SegmentIndex()
        index.append(start: 0, duration: 1, byteCount: 10)
        index.append(start: .nan, duration: .nan, byteCount: 10)
        #expect(index.segments[1].start == 1)
        #expect(index.flushedDuration == 1)
    }
}

/// End-to-end: synthetic camera frames → SegmentWriter → a file AVFoundation
/// can open while it is still being written, and after it is finished.
struct SegmentWriterTests {
    static func frame(at time: CMTime, index: Int) -> CMSampleBuffer? {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer)
        guard let pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, Int32(index * 7 % 255), CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: time,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }

    private func feed(_ writer: SegmentWriter, from start: CMTime, frames: Range<Int>) async throws {
        for i in frames {
            let time = CMTimeAdd(start, CMTime(value: CMTimeValue(i), timescale: 30))
            if let frame = Self.frame(at: time, index: i) { writer.append(frame, kind: .video) }
            try await Task.sleep(for: .milliseconds(4))
        }
    }

    @Test func recordingIsPlayableWhileWritingAndAfter() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "segment-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = SegmentWriter(fileURL: url)
        writer.prepare(expectsAudio: false)
        let start = CMTime(seconds: 1000, preferredTimescale: 600) // host-clock-like, far from 0

        try await feed(writer, from: start, frames: 0..<120) // 4 s
        // Let the encoder emit the fragments it has.
        for _ in 0..<50 where writer.flushedDuration < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(writer.error == nil)
        #expect(writer.flushedDuration >= 2, "fragments reach disk during recording")

        // Read while still recording: what is flushed must be playable.
        let live = AVURLAsset(url: url)
        let liveDuration = try await live.load(.duration).seconds
        #expect(liveDuration >= writer.flushedDuration - 0.1)
        let liveTracks = try await live.loadTracks(withMediaType: .video)
        #expect(liveTracks.count == 1)

        try await feed(writer, from: start, frames: 120..<180) // up to 6 s
        await writer.finish()
        #expect(writer.error == nil)

        let finished = AVURLAsset(url: url)
        let duration = try await finished.load(.duration).seconds
        #expect(abs(duration - 6) < 0.3, "whole recording, starting at 0")
        #expect(abs(writer.flushedDuration - duration) < 0.3)

        // A frame from inside the last 30 s window can be decoded.
        let generator = AVAssetImageGenerator(asset: finished)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, actual) = try await generator.image(at: CMTime(seconds: 5, preferredTimescale: 600))
        #expect(image.width == 640)
        #expect(abs(actual.seconds - 5) < 0.05)
    }
}

/// Sharing a clip of a live match: its window is written to its own MP4 without re-encoding.
struct LiveClipShareTests {
    @Test func clipOfLiveRecordingExportsForSharing() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "share-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = SegmentWriter(fileURL: url)
        writer.prepare(expectsAudio: false)
        let start = CMTime(seconds: 500, preferredTimescale: 600)
        for i in 0..<180 {
            let time = CMTimeAdd(start, CMTime(value: CMTimeValue(i), timescale: 30))
            if let frame = SegmentWriterTests.frame(at: time, index: i) { writer.append(frame, kind: .video) }
            try await Task.sleep(for: .milliseconds(4))
        }
        for _ in 0..<50 where writer.flushedDuration < 4 {
            try await Task.sleep(for: .milliseconds(100))
        }
        // Still recording, like a clip shared from the bench.
        let output = try await TeamStore.export(url, window: 1...4)
        defer { try? FileManager.default.removeItem(at: output) }
        let duration = try await AVURLAsset(url: output).load(.duration).seconds
        #expect(abs(duration - 3) < 1.1)
        await writer.finish()
    }
}

/// A match whose recording was cut off (app killed) is repaired at launch.
struct LiveRecoveryTests {
    @Test func repairsUnfinishedRecording() async throws {
        let container = try ModelContainer(for: Match.self, Clip.self, Marker.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let relative = "videos/recovery-test-\(UUID().uuidString).mp4"
        let url = MediaStore.url(for: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }

        // Write ~3 s and never call finish(), as if the app died.
        let writer = SegmentWriter(fileURL: url)
        writer.prepare(expectsAudio: false)
        let start = CMTime(value: 90_000, timescale: 30)
        for i in 0..<100 {
            let time = CMTimeAdd(start, CMTime(value: CMTimeValue(i), timescale: 30))
            if let frame = SegmentWriterTests.frame(at: time, index: i) { writer.append(frame, kind: .video) }
            try await Task.sleep(for: .milliseconds(4))
        }
        try await Task.sleep(for: .milliseconds(500))

        let match = Match(title: "Cut off", videoPath: relative, duration: 0, source: .live)
        match.isLiveRecording = true
        match.createdAt = .now.addingTimeInterval(-60)
        let current = Match(title: "Recording now", videoPath: relative, duration: 0, source: .live)
        current.isLiveRecording = true
        context.insert(match)
        context.insert(current)

        let repaired = await LiveRecovery.repair(context: context, before: .now.addingTimeInterval(-1))
        #expect(repaired == 1)
        #expect(!match.isLiveRecording)
        #expect(match.duration > 1.5)
        #expect(current.isLiveRecording)
    }
}

struct CameraPacketTests {
    @Test func roundTripsKeyframeWithParameterSets() {
        let packet = CameraPacket(time: 123_456_789_012, isKeyframe: true,
                                  parameterSets: [Data([0x67, 1, 2, 3]), Data([0x68, 9])], payload: Data(repeating: 7, count: 5000))
        #expect(CameraPacket(packet.encoded()) == packet)
    }

    @Test func roundTripsDeltaFrameWithoutParameterSets() {
        let packet = CameraPacket(time: -5, isKeyframe: false, parameterSets: [Data([1])], payload: Data([1, 2, 3]))
        #expect(packet.parameterSets.isEmpty)
        #expect(CameraPacket(packet.encoded()) == packet)
    }

    @Test func rejectsGarbage() {
        #expect(CameraPacket(Data()) == nil)
        #expect(CameraPacket(Data([0x00, 1, 2, 3])) == nil)
        var truncated = CameraPacket(time: 1, isKeyframe: true, parameterSets: [Data(repeating: 1, count: 40)], payload: Data()).encoded()
        truncated.removeLast(10)
        #expect(CameraPacket(truncated) == nil)
    }
}

/// Phone side → iPad side without the network: camera frames are encoded,
/// packed, unpacked and recorded without re-encoding.
struct PhoneCameraPipelineTests {
    @Test func encodedFramesAreRecordedWithoutReencoding() async throws {
        nonisolated final class Collected: @unchecked Sendable {
            let lock = NSLock()
            var packets: [Data] = []
        }
        let collected = Collected()
        let encoder = H264Encoder { packet in collected.lock.withLock { collected.packets.append(packet.encoded()) } }
        let start = CMTime(value: 60_000, timescale: 30)
        for i in 0..<90 {
            let time = CMTimeAdd(start, CMTime(value: CMTimeValue(i), timescale: 30))
            if let frame = SegmentWriterTests.frame(at: time, index: i) { encoder.encode(frame) }
        }
        encoder.stop()
        let packets = collected.lock.withLock { collected.packets }
        #expect(packets.count >= 85)
        #expect(CameraPacket(packets[0])?.isKeyframe == true)

        let url = FileManager.default.temporaryDirectory.appending(path: "peer-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = SegmentWriter(fileURL: url)
        writer.prepare(expectsAudio: false)
        var depacketizer = H264Depacketizer()
        let now = hostNow()
        for data in packets {
            let packet = try #require(CameraPacket(data))
            if let sample = depacketizer.sample(from: packet, now: now) {
                #expect(sample.imageBuffer == nil)
                writer.append(sample, kind: .video)
            }
            try await Task.sleep(for: .milliseconds(3))
        }
        await writer.finish()
        #expect(writer.error == nil)
        let duration = await MediaStore.duration(of: url)
        #expect(duration > 2.5)
    }
}
