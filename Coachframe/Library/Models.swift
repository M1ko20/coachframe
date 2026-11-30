import Foundation
import SwiftData

/// Where a video came from.
nonisolated enum MatchOrigin: String, Codable, Sendable {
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
    var sourceRaw: String = MatchOrigin.imported.rawValue
    var annotationsData: Data?
    /// True while the live mode writes the file. Still true at launch means the
    /// app ended mid-match; `LiveRecovery` then repairs the entry.
    var isLiveRecording: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \Clip.match)
    var clips: [Clip] = []

    @Relationship(deleteRule: .cascade, inverse: \Marker.match)
    var markers: [Marker] = []

    init(title: String, videoPath: String, duration: Double, source: MatchOrigin, date: Date = .now) {
        self.title = title
        self.videoPath = videoPath
        self.duration = duration
        self.sourceRaw = source.rawValue
        self.date = date
    }

    var source: MatchOrigin { MatchOrigin(rawValue: sourceRaw) ?? .imported }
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
    var kindRaw: String = ClipKind.clip.rawValue

    init(title: String, match: Match?, videoPath: String?, start: Double, end: Double, kind: ClipKind = .clip) {
        self.title = title
        self.match = match
        self.videoPath = videoPath
        self.start = start
        self.end = end
        self.kindRaw = kind.rawValue
    }

    var duration: Double { max(0, end - start) }
    var kind: ClipKind { ClipKind(rawValue: kindRaw) ?? .clip }
}

extension Clip {
    /// Moves a recorded analysis into the library as a new clip.
    static func saveAnalysis(_ file: URL, title: String, match: Match?, context: ModelContext) async throws -> Clip {
        let path = try MediaStore.importVideo(from: file)
        let stored = MediaStore.url(for: path)
        let duration = await MediaStore.duration(of: stored)
        let clip = Clip(title: title, match: match, videoPath: path, start: 0, end: duration, kind: .analysis)
        clip.thumbnailPath = await MediaStore.makeThumbnail(for: stored, at: min(1, duration / 2))
        context.insert(clip)
        try context.save()
        return clip
    }
}

nonisolated enum ClipKind: String, Codable, Sendable {
    /// A window into the match.
    case clip
    /// A recorded analysis (video, drawings and voice) with its own file.
    case analysis
    /// Several moments of a match joined into one file.
    case reel
}

/// A moment tagged during the match (goal, chance, mistake…).
@Model
final class Marker {
    var id: UUID = UUID()
    var match: Match?
    /// Seconds in the match recording.
    var time: Double = 0
    /// `MarkerType.id`: a built-in `MarkerKind` raw value or an own type.
    var kindRaw: String = MarkerKind.chance.rawValue
    /// The type's name when the marker was added, for when an own type is deleted.
    var name: String?
    var createdAt: Date = Date.now

    init(match: Match?, time: Double, type: MarkerType) {
        self.match = match
        self.time = time
        self.kindRaw = type.id
        self.name = type.name
    }
}

/// The built-in marker types.
nonisolated enum MarkerKind: String, CaseIterable, Codable, Sendable {
    case goalFor, goalAgainst, chance, mistake, powerPlay, penaltyKill
}

/// Anything the analysis workspace can open.
protocol Analyzable: AnyObject {
    var displayTitle: String { get }
    var mediaURL: URL? { get }
    /// Playable part of the file, or `nil` for all of it.
    var playWindow: ClosedRange<Double>? { get }
    var annotationsData: Data? { get set }
    /// Marker times relative to the start of `playWindow`.
    var markerTimes: [Double] { get }
    /// Called when the workspace closes (e.g. to upload edited drawings).
    func workspaceDidClose()
}

extension Analyzable {
    func workspaceDidClose() {}
}

extension Match: Analyzable {
    var displayTitle: String { title }
    var mediaURL: URL? { videoPath.isEmpty ? nil : MediaStore.url(for: videoPath) }
    var playWindow: ClosedRange<Double>? { nil }
    var markerTimes: [Double] { markers.map(\.time).sorted() }
}

extension Clip: Analyzable {
    var displayTitle: String { title }
    var mediaURL: URL? {
        if let videoPath { return MediaStore.url(for: videoPath) }
        return match?.mediaURL
    }
    var playWindow: ClosedRange<Double>? { videoPath == nil && end > start ? start...end : nil }
    var markerTimes: [Double] {
        guard let match, videoPath == nil else { return [] }
        return match.markers.map(\.time).filter { $0 >= start && $0 <= end }.map { $0 - start }.sorted()
    }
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
