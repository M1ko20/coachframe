import Foundation
import SwiftData

/// Where a video came from.
nonisolated enum VideoSource: String, Codable, Sendable {
    case imported
    case live
}

/// A match video: imported from Photos/Files or recorded in the live mode.
@Model
final class Match {
    var id: UUID = UUID()
    var title: String = ""
    var date: Date = Date.now
    var createdAt: Date = Date.now
    /// Path relative to `MediaStore.root`.
    var videoPath: String = ""
    var thumbnailPath: String?
    var duration: Double = 0
    var sourceRaw: String = VideoSource.imported.rawValue
    var annotationsData: Data?

    @Relationship(deleteRule: .cascade, inverse: \Clip.match)
    var clips: [Clip] = []

    init(title: String, videoPath: String, duration: Double, source: VideoSource, date: Date = .now) {
        self.title = title
        self.videoPath = videoPath
        self.duration = duration
        self.sourceRaw = source.rawValue
        self.date = date
    }

    var source: VideoSource { VideoSource(rawValue: sourceRaw) ?? .imported }
}

/// A part of a match: a time window into the match file, or a file of its own.
@Model
final class Clip {
    var id: UUID = UUID()
    var title: String = ""
    var createdAt: Date = Date.now
    var match: Match?
    /// Own file, if the clip was written out; otherwise the match file is used.
    var videoPath: String?
    var thumbnailPath: String?
    /// Window in the video file, seconds.
    var start: Double = 0
    var end: Double = 0
    var annotationsData: Data?

    init(title: String, match: Match?, videoPath: String?, start: Double, end: Double) {
        self.title = title
        self.match = match
        self.videoPath = videoPath
        self.start = start
        self.end = end
    }

    var duration: Double { max(0, end - start) }
}

/// Anything the analysis workspace can open.
protocol Analyzable: AnyObject {
    var displayTitle: String { get }
    var mediaURL: URL? { get }
    /// Playable part of the file, or `nil` for all of it.
    var playWindow: ClosedRange<Double>? { get }
    var annotationsData: Data? { get set }
}

extension Match: Analyzable {
    var displayTitle: String { title }
    var mediaURL: URL? { videoPath.isEmpty ? nil : MediaStore.url(for: videoPath) }
    var playWindow: ClosedRange<Double>? { nil }
}

extension Clip: Analyzable {
    var displayTitle: String { title }
    var mediaURL: URL? {
        if let videoPath { return MediaStore.url(for: videoPath) }
        return match?.mediaURL
    }
    var playWindow: ClosedRange<Double>? { videoPath == nil && end > start ? start...end : nil }
}

nonisolated enum AnnotationCoding {
    static func decode(_ data: Data?) -> [Annotation] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([Annotation].self, from: data)) ?? []
    }

    static func encode(_ annotations: [Annotation]) -> Data? {
        annotations.isEmpty ? nil : try? JSONEncoder().encode(annotations)
    }
}
