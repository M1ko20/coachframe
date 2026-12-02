import CloudKit
import Foundation
import SwiftData

nonisolated enum CloudConfig {
    /// iCloud container. Registered with the developer account on first signed build; cannot be renamed later.
    static let containerID = "iCloud.cz.mikolas.coachframe"

    enum RecordType {
        static let team = "Team"
        static let video = "Video"
        static let folder = "Folder"
        static let board = "Board"
        static let playlist = "Playlist"
    }

    /// Record field with the record name of the folder an item (or folder) is in; absent at the top.
    static let folderField = "folder"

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
    /// Record name of the team folder it is in; nil at the top of the team.
    var folder: String?
    /// `[TeamMarker]` as JSON: the match's markers, times relative to this video.
    var markersData: Data?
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
    var markerTimes: [Double] { markers.map(\.time).sorted() }
    var markers: [TeamMarker] { TeamMarker.decode(markersData) }

    func workspaceDidClose() {
        guard hasLocalEdits else { return }
        Task { await TeamStore.shared.pushAnnotations(of: self) }
    }
}

/// A marker as it travels with a shared video (the type by id, and its name
/// for coaches who don't have that type).
nonisolated struct TeamMarker: Codable, Hashable, Sendable {
    var time: Double
    var kind: String
    var name: String

    static func decode(_ data: Data?) -> [TeamMarker] {
        data.flatMap { try? JSONDecoder().decode([TeamMarker].self, from: $0) } ?? []
    }

    static func encode(_ markers: [TeamMarker]) -> Data? {
        markers.isEmpty ? nil : try? JSONEncoder().encode(markers)
    }
}

/// Local mirror of a folder in a team. Folders nest: `parent` is the record
/// name of the folder it is in, nil at the top.
@Model
final class SharedFolder {
    var key: String = ""
    var teamID: String = ""
    var recordName: String = ""
    var name: String = ""
    var parent: String?

    init(teamID: String, recordName: String) {
        self.teamID = teamID
        self.recordName = recordName
        key = "\(teamID)/\(recordName)"
    }
}

/// Local mirror of a playlist in a team: shared videos in order.
@Model
final class SharedPlaylist {
    var key: String = ""
    var teamID: String = ""
    var recordName: String = ""
    var title: String = ""
    var folder: String?
    /// Record names of the team's videos, in order, as JSON.
    var itemsData: Data?
    var sharedAt: Date = Date.now

    init(teamID: String, recordName: String) {
        self.teamID = teamID
        self.recordName = recordName
        key = "\(teamID)/\(recordName)"
    }

    var items: [String] {
        get { itemsData.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] }
        set { itemsData = try? JSONEncoder().encode(newValue) }
    }
}

/// Folders the coach starred, shown in the sidebar. Personal: kept on this device.
@Observable
final class FolderFavorites {
    static let shared = FolderFavorites()
    private static let storageKey = "favoriteTeamFolders"

    private(set) var keys: Set<String> = Set(UserDefaults.standard.stringArray(forKey: storageKey) ?? [])

    func contains(_ folder: SharedFolder) -> Bool { keys.contains(folder.key) }

    func toggle(_ folder: SharedFolder) {
        if keys.contains(folder.key) { keys.remove(folder.key) } else { keys.insert(folder.key) }
        UserDefaults.standard.set(Array(keys), forKey: Self.storageKey)
    }
}
