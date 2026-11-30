#if DEBUG
import SwiftData
import SwiftUI

/// Development helpers driven by launch arguments (simulator screenshots and checks):
/// - `-seedVideo <path>` imports a video once; it is also the live-mode "camera"
/// - `-seedCount <n>` imports it n times (library performance)
/// - `-openFirst YES` opens the newest match
/// - `-startLive YES` starts the live mode with the seed video as the camera
/// - `-autoClipAfter <s>` in the live mode: marks and opens a clip after s seconds
/// - `-demoDrawings YES` with `-openFirst`: adds sample drawings (App Store screenshots)
/// - `-cameraMode YES` opens Use as camera (with `-seedVideo` as the camera); `-autoAccept YES` accepts iPads
/// - `-livePeer YES` records from the first device found in camera mode
/// - `-openBoard YES` opens a tactics board with sample drawings
/// - `-openClip YES` opens a clip of the newest match (makes one if needed); `-startTrim YES` starts trimming it
enum DebugSeed {
    static func run(context: ModelContext, open: (OpenItem) -> Void, openBoard: (Board) -> Void,
                    openCameraMode: () -> Void, startLive: (LiveSession) -> Void) async {
        if defaults("cameraMode") {
            openCameraMode()
            return
        }
        if defaults("livePeer") {
            // Waits for a device in camera mode and records from it.
            let browser = CameraBrowser()
            browser.start()
            for _ in 0..<60 where browser.cameras.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            if let peer = browser.cameras.first {
                startLive(LiveSession(source: PeerVideoSource(browser: browser, peer: peer), title: "Debug peer", context: context))
            }
            return
        }
        if defaults("openBoard") {
            let board = (try? context.fetch(FetchDescriptor<Board>()))?.first ?? {
                let board = Board(title: "Power play 5 on 4")
                board.annotationsData = AnnotationCoding.encode(demoBoard)
                context.insert(board)
                try? context.save()
                return board
            }()
            openBoard(board)
            return
        }
        let defaults = UserDefaults.standard
        if let path = defaults.string(forKey: "seedVideo") {
            let wanted = max(1, defaults.integer(forKey: "seedCount"))
            let existing = (try? context.fetchCount(FetchDescriptor<Match>())) ?? 0
            if existing < wanted {
                let source = URL(filePath: path)
                for i in existing..<wanted {
                    guard let relative = try? MediaStore.importVideo(from: source) else { break }
                    let stored = MediaStore.url(for: relative)
                    let duration = await MediaStore.duration(of: stored)
                    let match = Match(title: i == 0 ? "Sample match" : "Sample match \(i + 1)", videoPath: relative,
                                      duration: duration, source: .imported,
                                      date: .now.addingTimeInterval(-Double(i) * 86_400))
                    match.thumbnailPath = await MediaStore.makeThumbnail(for: stored, at: Double(i % 30) + 1)
                    context.insert(match)
                    try? context.save()
                }
            }
            if defaults.bool(forKey: "startLive") {
                startLive(LiveSession(source: FileVideoSource(url: source(path)), title: String(localized: "League match"), context: context))
                return
            }
        }
        if defaults.bool(forKey: "openClip") {
            var descriptor = FetchDescriptor<Match>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 1
            if let match = try? context.fetch(descriptor).first {
                let clip = match.clips.first { $0.kind == .clip }
                    ?? Clip(title: "Debug clip", match: match, videoPath: nil, start: 10, end: 20)
                if clip.modelContext == nil {
                    context.insert(clip)
                    try? context.save()
                }
                open(.clip(clip))
                return
            }
        }
        if defaults.bool(forKey: "openFirst") {
            var descriptor = FetchDescriptor<Match>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 1
            if let match = try? context.fetch(descriptor).first {
                if defaults.bool(forKey: "demoDrawings"), match.annotationsData == nil {
                    match.annotationsData = AnnotationCoding.encode(demoAnnotations)
                    try? context.save()
                }
                open(.match(match))
            }
        }
    }

    private static var demoAnnotations: [Annotation] {
        func style(_ color: AnnotationColor, _ width: Double = 6, _ dash: StrokeDash = .solid) -> AnnotationStyle {
            AnnotationStyle(color: color, width: width, dash: dash)
        }
        return [
            Annotation(shape: .circle(center: CGPoint(x: 0.32, y: 0.58), radius: 70), style: style(.yellow), anchorTime: 0),
            Annotation(shape: .arrow(CGPoint(x: 0.36, y: 0.52), CGPoint(x: 0.62, y: 0.30)), style: style(.red, 10), anchorTime: 0),
            Annotation(shape: .line(CGPoint(x: 0.36, y: 0.64), CGPoint(x: 0.70, y: 0.72)), style: style(.white, 6, .dashed),
                       anchorTime: 0),
            Annotation(shape: .text(origin: CGPoint(x: 0.56, y: 0.16), string: String(localized: "Pass into space"), fontSize: 60),
                       style: style(.white), anchorTime: 0),
        ]
    }

    private static func source(_ path: String) -> URL { URL(filePath: path) }

    private static func defaults(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }

    private static var demoBoard: [Annotation] {
        let style = { (color: AnnotationColor, dash: StrokeDash) in AnnotationStyle(color: color, width: 6, dash: dash) }
        return [
            Annotation(shape: .circle(center: CGPoint(x: 0.62, y: 0.30), radius: 28), style: style(.yellow, .solid), anchorTime: 0),
            Annotation(shape: .circle(center: CGPoint(x: 0.66, y: 0.72), radius: 28), style: style(.yellow, .solid), anchorTime: 0),
            Annotation(shape: .circle(center: CGPoint(x: 0.80, y: 0.22), radius: 28), style: style(.yellow, .solid), anchorTime: 0),
            Annotation(shape: .circle(center: CGPoint(x: 0.82, y: 0.62), radius: 28), style: style(.yellow, .solid), anchorTime: 0),
            Annotation(shape: .circle(center: CGPoint(x: 0.73, y: 0.50), radius: 28), style: style(.yellow, .solid), anchorTime: 0),
            Annotation(shape: .arrow(CGPoint(x: 0.62, y: 0.34), CGPoint(x: 0.65, y: 0.66)), style: style(.white, .dashed), anchorTime: 0),
            Annotation(shape: .arrow(CGPoint(x: 0.68, y: 0.70), CGPoint(x: 0.80, y: 0.56)), style: style(.white, .dashed), anchorTime: 0),
            Annotation(shape: .arrow(CGPoint(x: 0.82, y: 0.58), CGPoint(x: 0.90, y: 0.49)), style: style(.red, .solid), anchorTime: 0),
            Annotation(shape: .text(origin: CGPoint(x: 0.56, y: 0.05), string: String(localized: "Pass into space"), fontSize: 44),
                       style: style(.white, .solid), anchorTime: 0),
        ]
    }
}
#endif
