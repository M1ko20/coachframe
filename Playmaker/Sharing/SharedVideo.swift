import CloudKit
import Foundation
import SwiftData

nonisolated enum CloudConfig {
    /// iCloud container. Registered with the developer account on first signed build; cannot be renamed later.
    static let containerID = "iCloud.app.playmaker.Playmaker"

    enum RecordType {
        static let team = "Team"
        static let video = "Video"
    }

    /// Record name of the one Team record in each team zone.
    static let teamRecordName = "team"
    static let teamZonePrefix = "team-"
}

nonisolated enum SharedVideoKind: String, Codable, Sendable {
    case match, clip, analysis
}

/// Identifies a team: a record zone owned by one coach, shared with the others.
nonisolated struct TeamRef: Hashable, Codable, Sendable, Identifiable {
    var zoneName: String
    var ownerName: String
    /// Whether this device's user created the team (zone in the private database).
    var isOwner: Bool

    var id: String { "\(ownerName)/\(zoneName)" }
    var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName, ownerName: ownerName) }
}

/// Local mirror of a video shared in a team. The list works offline; the video
/// file is downloaded on first open and kept in `MediaStore`.
@Model
final class SharedVideo {
    /// `TeamRef.id` + record name: unique across teams.
    var key: String = ""
    var teamID: String = ""
    var recordName: String = ""
    var title: String = ""
    var kindRaw: String = SharedVideoKind.clip.rawValue
    var duration: Double = 0
    var recordedAt: Date = Date.now
    var sharedAt: Date = Date.now
    /// Display name of the coach who shared it.
    var sharedBy: String = ""
    var localPath: String?
    var thumbnailPath: String?
    var annotationsData: Data?
    /// Drawings as last read from or written to iCloud; differs from
    /// `annotationsData` while local edits are not yet uploaded.
    var syncedAnnotationsData: Data?

    init(teamID: String, recordName: String) {
        self.teamID = teamID
        self.recordName = recordName
        key = "\(teamID)/\(recordName)"
    }

    var kind: SharedVideoKind { SharedVideoKind(rawValue: kindRaw) ?? .clip }
    var hasLocalEdits: Bool { annotationsData != syncedAnnotationsData }
    var isDownloaded: Bool {
        guard let localPath else { return false }
        return FileManager.default.fileExists(atPath: MediaStore.url(for: localPath).path)
    }
}

extension SharedVideo: Analyzable {
    var displayTitle: String { title }
    var mediaURL: URL? { localPath.map(MediaStore.url(for:)) }
    var playWindow: ClosedRange<Double>? { nil }
    var markerTimes: [Double] { [] }

    func workspaceDidClose() {
        guard hasLocalEdits else { return }
        Task { await TeamStore.shared.pushAnnotations(of: self) }
    }
}
