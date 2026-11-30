import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import Coachframe

/// Recording an analysis and exporting for players, end to end on real files.
struct ExportTests {
    private static let redLine = Annotation(
        shape: .line(CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.5)),
        style: AnnotationStyle(color: .red, width: 60, dash: .solid),
        anchorTime: 0
    )

    private static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "export-test-\(UUID().uuidString).mp4")
    }

    /// Writes `seconds` of grey 640×360 video, optionally with drawings burned in.
    private static func makeVideo(seconds: Double, annotations: [Annotation] = []) async throws -> URL {
        let engine = try RecordingEngine(url: temporaryURL(), size: CGSize(width: 640, height: 360), withVoice: false)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let frames = Int(seconds * 30)
        for i in 0...frames {
            engine.append(grey, annotations: annotations, at: CMTime(value: CMTimeValue(3000 + i), timescale: 30))
            try await Task.sleep(for: .milliseconds(34))
        }
        return try await engine.finish()
    }

    /// RGB of the pixel at a normalized point of the frame at `time`.
    private static func pixel(in url: URL, at time: Double, point: CGPoint) async throws -> (r: Int, g: Int, b: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
        var data = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let x = point.x * CGFloat(image.width), y = (1 - point.y) * CGFloat(image.height)
        ctx.draw(image, in: CGRect(x: -x, y: -y, width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    private static func isRed(_ p: (r: Int, g: Int, b: Int)) -> Bool { p.r > 200 && p.g < 110 && p.b < 110 }
    private static func isGrey(_ p: (r: Int, g: Int, b: Int)) -> Bool { abs(p.r - p.g) < 20 && abs(p.g - p.b) < 20 }

    @Test func recordedAnalysisHasDrawingsBurnedIn() async throws {
        let url = try await Self.makeVideo(seconds: 1, annotations: [Self.redLine])
        defer { try? FileManager.default.removeItem(at: url) }
        let duration = await MediaStore.duration(of: url)
        #expect(abs(duration - 1) < 0.15)
        #expect(Self.isRed(try await Self.pixel(in: url, at: 0.5, point: CGPoint(x: 0.5, y: 0.5))))
        #expect(Self.isGrey(try await Self.pixel(in: url, at: 0.5, point: CGPoint(x: 0.5, y: 0.15))))
    }

    @Test func recordedAnalysisKeepsVoice() async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let engine = try RecordingEngine(url: Self.temporaryURL(), size: CGSize(width: 640, height: 360),
                                         withVoice: false, voiceFormat: format)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let start = CMTime(value: 3000, timescale: 30)
        for i in 0...30 {
            let time = CMTimeAdd(start, CMTime(value: CMTimeValue(i), timescale: 30))
            engine.append(grey, annotations: [], at: time)
            // 1470 samples = 1/30 s of a 440 Hz tone.
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1470)!
            buffer.frameLength = 1470
            for n in 0..<1470 {
                buffer.floatChannelData![0][n] = 0.3 * sin(Float(i * 1470 + n) * 2 * .pi * 440 / 44_100)
            }
            engine.appendVoice(buffer, at: time)
            try await Task.sleep(for: .milliseconds(34))
        }
        let url = try await engine.finish()
        defer { try? FileManager.default.removeItem(at: url) }
        let audio = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
        if let track = audio.first {
            let range = try await track.load(.timeRange)
            #expect(range.duration.seconds > 0.8)
        }
    }

    @Test func exportKeepsWindowAndBurnsInDrawings() async throws {
        let source = try await Self.makeVideo(seconds: 2)
        let output = Self.temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: output)
        }
        try await VideoExporter.export(source, window: 0.5...1.5, annotations: [Self.redLine], to: output) { _ in }
        let duration = await MediaStore.duration(of: output)
        #expect(abs(duration - 1) < 0.15)
        #expect(Self.isRed(try await Self.pixel(in: output, at: 0.5, point: CGPoint(x: 0.5, y: 0.5))))
        #expect(Self.isGrey(try await Self.pixel(in: output, at: 0.5, point: CGPoint(x: 0.5, y: 0.15))))
    }

    @Test func reelJoinsParts() async throws {
        let source = try await Self.makeVideo(seconds: 3)
        let output = Self.temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: output)
        }
        try await VideoExporter.exportReel(source, parts: [0...0.5, 1.5...2.5], to: output) { _ in }
        let duration = await MediaStore.duration(of: output)
        #expect(abs(duration - 1.5) < 0.2)
    }

    @Test func outputSizeFitsFullHDAndStaysEven() {
        #expect(AnalysisRecorder.outputSize(for: CGSize(width: 3840, height: 2160)) == CGSize(width: 1920, height: 1080))
        #expect(AnalysisRecorder.outputSize(for: CGSize(width: 1080, height: 1920)) == CGSize(width: 1080, height: 1920))
        let odd = AnalysisRecorder.outputSize(for: CGSize(width: 1001, height: 563))
        #expect(Int(odd.width) % 2 == 0 && Int(odd.height) % 2 == 0)
    }

    @Test func exportFileNamesAreSafe() {
        #expect(ExportCenter.fileName(for: "Zápas: A/B?") == "Zápas A B.mp4")
        #expect(ExportCenter.fileName(for: "  ") == "Video.mp4")
    }
}

struct StageZoomTests {
    private let size = CGSize(width: 1000, height: 600)

    @Test func pinchKeepsTheAnchorInPlace() {
        var zoom = StageZoom()
        let anchor = CGPoint(x: 300, y: 200)
        let before = zoom.toContent(anchor)
        zoom.zoom(by: 2, anchor: anchor, in: size)
        #expect(zoom.scale == 2)
        let after = zoom.toContent(anchor)
        #expect(abs(after.x - before.x) < 0.001 && abs(after.y - before.y) < 0.001)
    }

    @Test func contentAlwaysCoversTheStage() {
        var zoom = StageZoom()
        zoom.zoom(by: 3, anchor: CGPoint(x: 0, y: 0), in: size)
        zoom.pan(by: CGSize(width: 500, height: 500), in: size)
        #expect(zoom.offset == .zero)
        zoom.pan(by: CGSize(width: -10_000, height: -10_000), in: size)
        #expect(zoom.offset == CGSize(width: -2000, height: -1200))
        zoom.zoom(by: 0.1, anchor: CGPoint(x: 500, y: 300), in: size)
        #expect(zoom.scale == 1 && zoom.offset == .zero)
    }
}

struct ReelPlannerTests {
    @Test func windowsAroundMarkersAreClampedAndMerged() {
        let parts = ReelPlanner.parts(times: [30, 5, 33, 100], before: 8, after: 4, duration: 102)
        #expect(parts == [0...9, 22...37, 92...102])
        #expect(ReelPlanner.totalDuration(parts) == 9 + 15 + 10)
    }

    @Test func noMarkersNoParts() {
        #expect(ReelPlanner.parts(times: [], before: 8, after: 4, duration: 60).isEmpty)
    }
}

struct TrimSelectionTests {
    @Test func windowAddsMarginInsideTheFile() {
        let trim = TrimSelection(clip: 10...40, fileDuration: 45)
        #expect(trim.window == 0...45)
        #expect(trim.inPoint == 10 && trim.outPoint == 40)
        #expect(trim.fileRange == 10...40)
    }

    @Test func handlesKeepOrderAndMinimumLength() {
        var trim = TrimSelection(clip: 100...130, fileDuration: 600)
        #expect(trim.window == 85...145)
        trim.setIn(50)
        #expect(trim.inPoint == trim.outPoint - TrimSelection.minimumLength)
        trim.setIn(-5)
        #expect(trim.inPoint == 0)
        trim.setOut(1000)
        #expect(trim.outPoint == 60)
        #expect(trim.fileRange == 85...145)
    }
}

@MainActor
struct BoardLayoutTests {
    @Test func wideStageKeepsTheRinkFlat() {
        let layout = BoardLayout(stage: CGSize(width: 1000, height: 600))
        #expect(!layout.isRotated)
        #expect(layout.boardPoint(CGPoint(x: 500, y: 300)) == CGPoint(x: layout.board.width / 2, y: layout.board.height / 2))
    }

    @Test func tallStageTurnsTheRinkAndMapsTouches() {
        let layout = BoardLayout(stage: CGSize(width: 400, height: 800))
        #expect(layout.isRotated)
        // Turned clockwise: the rink's left end is at the top of the screen.
        let top = layout.boardPoint(CGPoint(x: 200, y: 400 - layout.board.width / 2))
        #expect(abs(top.x) < 0.001)
        #expect(abs(top.y - layout.board.height / 2) < 0.001)
        // The rink's top edge is on the right of the screen.
        let right = layout.boardPoint(CGPoint(x: 200 + layout.board.height / 2, y: 400))
        #expect(abs(right.x - layout.board.width / 2) < 0.001)
        #expect(abs(right.y) < 0.001)
    }
}

struct SpotlightTests {
    @Test func keysInterpolateAndHoldAfterTheLast() {
        let keys = [SpotlightKey(time: 1, center: CGPoint(x: 0.2, y: 0.5), radius: 60),
                    SpotlightKey(time: 2, center: CGPoint(x: 0.4, y: 0.5), radius: 60)]
        #expect(Spotlight.key(keys, at: 0.5) == nil)
        #expect(abs((Spotlight.key(keys, at: 1.5)?.center.x ?? 0) - 0.3) < 0.0001)
        #expect(Spotlight.key(keys, at: 2.3)?.center.x == 0.4)
        #expect(Spotlight.key(keys, at: 2 + Spotlight.hold + 0.1) == nil)

        let line = Annotation(shape: .line(.zero, CGPoint(x: 1, y: 1)), style: Tool.defaultStyle(for: .line), anchorTime: 0)
        let light = Annotation(shape: .spotlight(keys), style: Tool.defaultStyle(for: .spotlight), anchorTime: 1)
        #expect([line, light].frozen(at: 0.2).count == 1)
        let frozen = [line, light].frozen(at: 1.5)
        #expect(frozen.count == 2)
        if case .spotlight(let still) = frozen[1].shape { #expect(still.count == 1) } else { Issue.record("not a spotlight") }
    }

    @Test func tokensGetTheNextFreeNumberPerColour() {
        func token(_ label: String, _ color: AnnotationColor) -> Annotation {
            var style = Tool.defaultStyle(for: .player)
            style.color = color
            return Annotation(shape: .player(center: .zero, label: label, radius: 26), style: style, anchorTime: 0)
        }
        let board = [token("1", .blue), token("2", .blue), token("4", .blue), token("1", .red)]
        #expect(nextTokenLabel(in: board, color: .blue) == "3")
        #expect(nextTokenLabel(in: board, color: .red) == "2")
        #expect(nextTokenLabel(in: board, color: .yellow) == "1")
    }

    /// A white player token moving right on grey video; the tracker must follow it.
    @Test func trackerFollowsAMovingPlayer() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "track-\(UUID().uuidString).mp4")
        let engine = try RecordingEngine(url: url, size: CGSize(width: 640, height: 360), withVoice: false)
        let grey = CIImage(color: CIColor(red: 0.3, green: 0.35, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        var style = Tool.defaultStyle(for: .player)
        style.color = .white
        let frames = 60
        func x(_ i: Int) -> CGFloat { 0.2 + 0.4 * CGFloat(i) / CGFloat(frames) }
        for i in 0...frames {
            let token = Annotation(shape: .player(center: CGPoint(x: x(i), y: 0.5), label: "7", radius: 70),
                                   style: style, anchorTime: 0)
            engine.append(grey, annotations: [token], at: CMTime(value: CMTimeValue(3000 + i), timescale: 30))
            try await Task.sleep(for: .milliseconds(34))
        }
        let video = try await engine.finish()
        defer { try? FileManager.default.removeItem(at: video) }

        let positions = try await SpotlightTracker.track(url: video, at: CGPoint(x: x(0), y: 0.5), from: 0, until: 2)
        #expect(positions.count > 30)
        let last = try #require(positions.last)
        let expected = x(Int((last.time * 30).rounded()))
        #expect(abs(last.center.x - expected) < 0.05)
        #expect(abs(last.center.y - 0.5) < 0.05)
    }
}
