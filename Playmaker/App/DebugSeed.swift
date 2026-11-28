#if DEBUG
import SwiftData
import SwiftUI

/// Development helpers driven by launch arguments (simulator screenshots and checks):
/// - `-seedVideo <path>` imports a video once; it is also the live-mode "camera"
/// - `-seedCount <n>` imports it n times (library performance)
/// - `-openFirst YES` opens the newest match
/// - `-startLive YES` starts the live mode with the seed video as the camera
/// - `-autoClipAfter <s>` in the live mode: marks and opens a clip after s seconds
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
            if let match = try? context.fetch(descriptor).first { open(.match(match)) }
        }
    }

    private static func source(_ path: String) -> URL { URL(filePath: path) }
}
#endif
