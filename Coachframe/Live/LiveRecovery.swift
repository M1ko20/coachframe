import Foundation
import SwiftData

/// Repairs matches whose live recording did not finish (crash, battery, the
/// app was closed). The file itself is fine: every fragment on disk is
/// playable. Only the duration and thumbnail in the library are stale.
enum LiveRecovery {
    /// When this run of the app started; set in `CoachframeApp.init`. Matches
    /// created later belong to a live session of this run and are left alone.
    static var launchDate = Date.now

    /// Returns how many matches were repaired.
    @discardableResult
    static func repair(context: ModelContext, before date: Date = launchDate) async -> Int {
        let descriptor = FetchDescriptor<Match>(predicate: #Predicate { $0.isLiveRecording && $0.createdAt < date })
        guard let matches = try? context.fetch(descriptor), !matches.isEmpty else { return 0 }
        for match in matches {
            if let url = match.mediaURL, FileManager.default.fileExists(atPath: url.path) {
                let duration = await MediaStore.duration(of: url)
                match.duration = max(match.duration, duration)
                if match.thumbnailPath == nil {
                    match.thumbnailPath = await MediaStore.makeThumbnail(for: url, at: min(5, match.duration / 2))
                }
            }
            match.isLiveRecording = false
        }
        try? context.save()
        return matches.count
    }
}
