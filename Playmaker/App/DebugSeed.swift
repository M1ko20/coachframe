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
enum DebugSeed {
    static func run(context: ModelContext, open: (OpenItem) -> Void, startLive: (LiveSession) -> Void) async {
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
                startLive(LiveSession(source: FileVideoSource(url: source(path)), title: "Debug live", context: context))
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
}
#endif
