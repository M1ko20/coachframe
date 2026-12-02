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
/// - `-rtspURL <url>` records from an IP camera (RTSP)
/// - `-livePeer YES` records from the first device found in camera mode
/// - `-openBoard YES` opens a tactics board with sample drawings
/// - Promo: `-landscape YES`, `-seekTo <s>`, `-demoDraw YES` (draws stroke by stroke),
///   `-demoSpotlight x,y` (tracks the player there), `-autoPlay YES`, `-holdSpotlight YES` (stays on the frame)
/// - `-cloudSchemaSeed YES` (device) writes every CloudKit record type and field into the Development schema
/// - `-demoTeam YES` shows a local demo team with folders, a video, a board and a playlist (no iCloud)
/// - `-openClip YES` opens a clip of the newest match (makes one if needed); `-startTrim YES` starts trimming it
enum DebugSeed {
    static func run(context: ModelContext, open: (OpenItem) -> Void, openBoard: (Board) -> Void,
                    openCameraMode: () -> Void, startLive: (LiveSession) -> Void,
                    select: (SidebarItem) -> Void, present: ([Clip]) -> Void) async {
        if defaults("cameraMode") {
            openCameraMode()
            return
        }
        if let rtsp = UserDefaults.standard.string(forKey: "rtspURL"), let url = URL(string: rtsp) {
            // Records from an IP camera (or an RTSP server on the Mac standing in for one).
            startLive(LiveSession(source: RTSPVideoSource(url: url), title: String(localized: "League match"), context: context))
            return
        }
        if defaults("livePeer") {
            // Waits for a device in camera mode and records from it.
            let browser = CameraBrowser()
            browser.start()
            for _ in 0..<60 where browser.cameras.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            if let peer = browser.cameras.first {
                startLive(LiveSession(source: PeerVideoSource(browser: browser, peer: peer), title: String(localized: "League match"), context: context))
            }
            return
        }
        if defaults("cloudSchemaSeed") {
            await TeamStore.shared.debugSeedCloudSchema()
            return
        }
        if defaults("demoTeam") {
            // A team that exists only on this device, to look at the team screens without iCloud.
            if let team = TeamStore.shared.debugDemoTeam(context: context) { select(.team(team.id)) }
            return
        }
        if defaults("openBoard") {
            let board = (try? context.fetch(FetchDescriptor<Board>()))?.first(where: { $0.teamID == nil }) ?? {
                let cs = Locale.preferredLanguages.first?.hasPrefix("cs") ?? false
                let board = Board(title: cs ? "Přesilovka 5 na 4" : "Power play 5 on 4")
                board.steps = demoBoardSteps
                context.insert(board)
                try? context.save()
                return board
            }()
            if let layout = UserDefaults.standard.string(forKey: "boardLayout").flatMap(RinkLayout.init(rawValue:)) {
                board.layout = layout
            }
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
                    let match = Match(title: demoMatchTitle(i), videoPath: relative,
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
        if defaults.bool(forKey: "demoPlaylist") {
            // Two clips of the newest match in a playlist; `-present YES` plays it.
            var descriptor = FetchDescriptor<Match>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 1
            if let match = try? context.fetch(descriptor).first {
                let clips = [Clip(title: String(localized: "Pass into space"), match: match, videoPath: nil, start: 7, end: 11),
                             Clip(title: String(localized: "Breakout"), match: match, videoPath: nil, start: 12, end: 17)]
                clips.forEach(context.insert)
                let playlist = Playlist(title: "Meeting before the final")
                playlist.add(clips)
                context.insert(playlist)
                try? context.save()
                select(.playlists)
                if defaults.bool(forKey: "present") { present(clips) }
                return
            }
        }
        // `-showClips YES`: open the Clips section (folders).
        if defaults.bool(forKey: "showClips") { select(.clips) }
        if defaults.bool(forKey: "openFirst") {
            var descriptor = FetchDescriptor<Match>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 1
            if let match = try? context.fetch(descriptor).first {
                if defaults.bool(forKey: "demoDrawings"), match.annotationsData == nil {
                    match.annotationsData = AnnotationCoding.encode(demoAnnotations)
                    try? context.save()
                }
                if defaults.bool(forKey: "demoMarkers"), match.markers.isEmpty {
                    let kinds: [MarkerKind] = [.chance, .goalFor, .chance, .mistake, .powerPlay, .goalFor, .chance,
                                               .goalAgainst, .chance, .penaltyKill, .mistake, .goalFor]
                    for (i, kind) in kinds.enumerated() {
                        let time = match.duration * (Double(i) + 0.5) / Double(kinds.count)
                        context.insert(Marker(match: match, time: time, type: .builtIn(kind)))
                    }
                    try? context.save()
                }
                open(.match(match))
            }
        }
    }

    /// Drawings that fit the promo footage (floorball, 9 s in): the ball carrier,
    /// the pass into space and the run onto it.
    static var demoAnnotations: [Annotation] {
        func style(_ color: AnnotationColor, _ width: Double = 6, _ dash: StrokeDash = .solid) -> AnnotationStyle {
            AnnotationStyle(color: color, width: width, dash: dash)
        }
        return [
            Annotation(shape: .circle(center: CGPoint(x: 0.545, y: 0.55), radius: 80), style: style(.yellow), anchorTime: 0),
            Annotation(shape: .arrow(CGPoint(x: 0.52, y: 0.62), CGPoint(x: 0.41, y: 0.78)), style: style(.red, 10), anchorTime: 0),
            Annotation(shape: .arrow(CGPoint(x: 0.31, y: 0.60), CGPoint(x: 0.37, y: 0.77)), style: style(.white, 6, .dashed),
                       anchorTime: 0),
            Annotation(shape: .text(origin: CGPoint(x: 0.42, y: 0.80), string: String(localized: "Pass into space"), fontSize: 56),
                       style: style(.white), anchorTime: 0),
        ]
    }

    /// Draws `demoAnnotations` stroke by stroke, as a coach would (promo recording).
    static func drawDemo(store: AnnotationStore, tools: ToolState) async {
        for annotation in demoAnnotations {
            tools.tool = annotation.tool
            try? await Task.sleep(for: .milliseconds(350))
            let steps = 14
            var shown = annotation
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps)
                switch annotation.shape {
                case .arrow(let a, let b):
                    shown.shape = .arrow(a, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                case .circle(let center, let radius):
                    shown.shape = .circle(center: center, radius: radius * Double(t))
                default:
                    if step < steps { continue }
                }
                if step == 1 || (step == steps && store.annotations.last?.id != annotation.id) {
                    store.add(shown)
                } else {
                    store.replace(shown)
                }
                try? await Task.sleep(for: .milliseconds(28))
            }
            try? await Task.sleep(for: .milliseconds(450))
        }
        tools.tool = .pen
    }

    /// Turns the app to landscape (simulator recordings; the Simulator itself cannot be turned from a script).
    static func applyOrientation() {
        guard UserDefaults.standard.bool(forKey: "landscape"),
              let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
            print("landscape request failed: \(error)")
        }
        // A request made before the scene is active is sometimes ignored; ask again.
        Task { @MainActor in
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(500))
                guard scene.effectiveGeometry.interfaceOrientation.isPortrait else { return }
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
        }
    }

    /// Match names for the library in screenshots and the promo.
    static func demoMatchTitle(_ index: Int) -> String {
        let titles: [LocalizedStringResource] = ["Final", "Semifinal 2", "League round 14", "League round 13",
                                                  "Cup, 3rd round", "League round 12", "Friendly match", "League round 11"]
        return String(localized: titles[index % titles.count])
    }

    private static func source(_ path: String) -> URL { URL(filePath: path) }

    private static func defaults(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }

    /// Two steps of a power play: the players move from the first to the second.
    static var demoBoardSteps: [[Annotation]] {
        func token(_ id: UUID, _ x: CGFloat, _ y: CGFloat, _ label: String, _ color: AnnotationColor) -> Annotation {
            Annotation(id: id, shape: .player(center: CGPoint(x: x, y: y), label: label, radius: 26),
                       style: AnnotationStyle(color: color, width: 6, dash: .solid), anchorTime: 0)
        }
        let ids = (0..<9).map { _ in UUID() }
        let ballID = UUID()
        func ball(_ x: CGFloat, _ y: CGFloat) -> Annotation {
            Annotation(id: ballID, shape: .ball(center: CGPoint(x: x, y: y), radius: 13),
                       style: Tool.defaultStyle(for: .ball), anchorTime: 0)
        }
        func arrow(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                   _ color: AnnotationColor, _ dash: StrokeDash) -> Annotation {
            Annotation(shape: .arrow(CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2)),
                       style: AnnotationStyle(color: color, width: 6, dash: dash), anchorTime: 0)
        }
        let first = [
            token(ids[0], 0.60, 0.25, "1", .blue), token(ids[1], 0.60, 0.75, "2", .blue), token(ids[2], 0.74, 0.20, "3", .blue),
            token(ids[3], 0.76, 0.80, "4", .blue), token(ids[4], 0.70, 0.50, "5", .blue),
            token(ids[5], 0.84, 0.35, "1", .red), token(ids[6], 0.84, 0.65, "2", .red), token(ids[7], 0.76, 0.42, "3", .red),
            token(ids[8], 0.76, 0.58, "4", .red), ball(0.63, 0.73),
        ]
        let second = [
            token(ids[0], 0.62, 0.35, "1", .blue), token(ids[1], 0.66, 0.78, "2", .blue), token(ids[2], 0.82, 0.18, "3", .blue),
            token(ids[3], 0.84, 0.72, "4", .blue), token(ids[4], 0.78, 0.50, "5", .blue),
            token(ids[5], 0.86, 0.30, "1", .red), token(ids[6], 0.87, 0.60, "2", .red), token(ids[7], 0.74, 0.40, "3", .red),
            token(ids[8], 0.80, 0.62, "4", .red), ball(0.825, 0.66),
            // 2 passes to 5, 5 to 4, 4 shoots.
            arrow(0.675, 0.745, 0.77, 0.535, .white, .dashed),
            arrow(0.79, 0.54, 0.835, 0.68, .white, .dashed),
            arrow(0.855, 0.685, 0.93, 0.515, .red, .solid),
        ]
        return [first, second]
    }
}
#endif
