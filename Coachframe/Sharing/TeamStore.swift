import AVFoundation
import CloudKit
import Observation
import SwiftData
import UIKit

/// Teams of coaches sharing videos through CloudKit, with no server of our own.
///
/// A team is a record zone in its creator's private iCloud database, shared
/// with a zone-wide `CKShare`. Invited coaches see it in their shared
/// database and can add videos to it. Each video is a `Video` record with the
/// file and poster as `CKAsset`s and the drawings as JSON, so everybody sees
/// the same clip with the same drawings. Storage counts against the iCloud
/// of the team's creator.
@Observable
final class TeamStore {
    static let shared = TeamStore()

    struct Team: Identifiable, Hashable {
        var ref: TeamRef
        var name: String
        var id: String { ref.id }
    }

    struct Upload: Identifiable {
        let id = UUID()
        var title: String
        var teamName: String
        var progress: Double = 0
        var error: String?
    }

    enum Availability: Equatable {
        case unknown, available, noAccount, restricted, unavailable(String)
    }

    private(set) var teams: [Team] = []
    private(set) var availability: Availability = .unknown
    private(set) var isRefreshing = false
    private(set) var uploads: [Upload] = []
    /// Ids of videos currently downloading, with progress 0–1.
    private(set) var downloads: [String: Double] = [:]
    var lastError: String?
    /// Something from the library waiting for the coach to pick a team folder.
    var pendingShare: ShareItem?
    @ObservationIgnored private var lastSync: [String: Date] = [:]

    @ObservationIgnored private var _container: CKContainer?
    /// Created on first use, so the app runs (without teams) even where iCloud is not set up.
    var container: CKContainer {
        if let _container { return _container }
        let made = CKContainer(identifier: CloudConfig.containerID)
        _container = made
        return made
    }

    func database(for ref: TeamRef) -> CKDatabase {
        ref.isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
    }

    // MARK: Teams

    #if DEBUG
    /// `-demoTeam`: a team that lives only on this device.
    func debugInstall(_ team: Team) {
        availability = .available
        teams = [team]
        debugOnly = true
    }
    @ObservationIgnored private var debugOnly = false
    #endif

    func refresh() async {
        #if DEBUG
        if debugOnly { return }
        #endif
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let status = try await container.accountStatus()
            #if DEBUG
            if debugOnly { return }
            #endif
            switch status {
            case .available: availability = .available
            case .noAccount: availability = .noAccount; return
            case .restricted: availability = .restricted; return
            default: availability = .unavailable(String(localized: "iCloud is not available right now.")); return
            }
            var found: [Team] = []
            let own = try await container.privateCloudDatabase.allRecordZones()
                .filter { $0.zoneID.zoneName.hasPrefix(CloudConfig.teamZonePrefix) }
            for zone in own {
                let ref = TeamRef(zoneName: zone.zoneID.zoneName, ownerName: zone.zoneID.ownerName, isOwner: true)
                switch await teamRecordName(ref) {
                case .name(let name):
                    found.append(Team(ref: ref, name: name))
                case .missing:
                    // Left over from a team that failed to be created: no name, no share. Remove it.
                    _ = try? await container.privateCloudDatabase.modifyRecordZones(saving: [], deleting: [zone.zoneID])
                case .unknown:
                    found.append(Team(ref: ref, name: String(localized: "Team")))
                }
            }
            let joined = try await container.sharedCloudDatabase.allRecordZones()
            for zone in joined {
                let ref = TeamRef(zoneName: zone.zoneID.zoneName, ownerName: zone.zoneID.ownerName, isOwner: false)
                found.append(Team(ref: ref, name: await teamName(ref) ?? String(localized: "Team")))
            }
            teams = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            report(error)
        }
    }

    private enum TeamRecordLookup { case name(String), missing, unknown }

    private func teamRecordName(_ ref: TeamRef) async -> TeamRecordLookup {
        let id = CKRecord.ID(recordName: CloudConfig.teamRecordName, zoneID: ref.zoneID)
        do {
            let record = try await database(for: ref).record(for: id)
            return .name(record["name"] as? String ?? String(localized: "Team"))
        } catch let error as CKError where error.code == .unknownItem {
            return .missing
        } catch {
            return .unknown
        }
    }

    private func teamName(_ ref: TeamRef) async -> String? {
        let id = CKRecord.ID(recordName: CloudConfig.teamRecordName, zoneID: ref.zoneID)
        return (try? await database(for: ref).record(for: id))?["name"] as? String
    }

    func createTeam(named name: String) async throws -> Team {
        let zone = CKRecordZone(zoneName: CloudConfig.teamZonePrefix + UUID().uuidString)
        let db = container.privateCloudDatabase
        _ = try await db.modifyRecordZones(saving: [zone], deleting: [])

        let teamRecord = CKRecord(recordType: CloudConfig.RecordType.team,
                                  recordID: CKRecord.ID(recordName: CloudConfig.teamRecordName, zoneID: zone.zoneID))
        teamRecord["name"] = name
        let share = CKShare(recordZoneID: zone.zoneID)
        share[CKShare.SystemFieldKey.title] = name
        share.publicPermission = .none
        do {
            let (results, _) = try await db.modifyRecords(saving: [teamRecord, share], deleting: [])
            for result in results.values { _ = try result.get() }
        } catch {
            // Don't leave a nameless half-made team behind.
            _ = try? await db.modifyRecordZones(saving: [], deleting: [zone.zoneID])
            throw error
        }

        let team = Team(ref: TeamRef(zoneName: zone.zoneID.zoneName, ownerName: zone.zoneID.ownerName, isOwner: true),
                        name: name)
        teams.append(team)
        teams.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return team
    }

    /// The team's share, for inviting coaches. The owner gets a new one if it is missing.
    func share(for team: Team) async throws -> CKShare {
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: team.ref.zoneID)
        do {
            if let share = try await database(for: team.ref).record(for: id) as? CKShare { return share }
        } catch let error as CKError where error.code == .unknownItem && team.ref.isOwner {
            let share = CKShare(recordZoneID: team.ref.zoneID)
            share[CKShare.SystemFieldKey.title] = team.name
            share.publicPermission = .none
            let saved = try await container.privateCloudDatabase.save(share)
            if let share = saved as? CKShare { return share }
        }
        throw TeamError.noShare
    }

    /// The owner deletes the team for everyone; a member only leaves it.
    func remove(_ team: Team, context: ModelContext) async {
        do {
            if team.ref.isOwner {
                _ = try await container.privateCloudDatabase.modifyRecordZones(saving: [], deleting: [team.ref.zoneID])
            } else {
                let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: team.ref.zoneID)
                _ = try await container.sharedCloudDatabase.deleteRecord(withID: shareID)
            }
            teams.removeAll { $0.id == team.id }
            removeLocalMirror(of: team.id, keeping: nil, context: context)
            Self.setChangeToken(nil, for: team.id)
            try? context.save()
        } catch {
            report(error)
        }
    }

    /// Accepting an invitation link opened on this device.
    func accept(_ metadata: CKShare.Metadata) async {
        do {
            _ = try await container.accept(metadata)
            await refresh()
        } catch {
            report(error)
        }
    }

    // MARK: Sync

    /// Mirrors everything in the team into SwiftData: folders, videos (metadata,
    /// poster, drawings, markers), boards and playlists. Video files are not downloaded here.
    func sync(_ team: Team, context: ModelContext) async {
        #if DEBUG
        if team.ref.ownerName == Self.demoOwner { return }
        #endif
        let db = database(for: team.ref)
        let names = await participantNames(team)
        // With a token only what changed since the last sync comes down (and its posters).
        let previous = Self.changeToken(for: team.id)
        do {
            var token = previous
            var seen = Set<String>()
            var deleted = Set<String>()
            repeat {
                let changes = try await db.recordZoneChanges(
                    inZoneWith: team.ref.zoneID, since: token,
                    desiredKeys: ["title", "kind", "duration", "recordedAt", "annotations", "thumbnail",
                                  CloudConfig.folderField, "markers", "name", "parent", "steps", "layout", "speed", "items"],
                    resultsLimit: nil
                )
                for (id, result) in changes.modificationResultsByID {
                    guard let record = try? result.get().record else { continue }
                    switch record.recordType {
                    case CloudConfig.RecordType.video: upsertVideo(record, team: team, names: names, context: context)
                    case CloudConfig.RecordType.folder: upsertFolder(record, team: team, context: context)
                    case CloudConfig.RecordType.board: upsertBoard(record, team: team, context: context)
                    case CloudConfig.RecordType.playlist: upsertPlaylist(record, team: team, context: context)
                    default: continue
                    }
                    seen.insert(id.recordName)
                }
                deleted.formUnion(changes.deletions.map(\.recordID.recordName))
                token = changes.changeToken
                if !changes.moreComing { break }
            } while true
            if previous == nil {
                // A full listing: whatever is not in it is gone.
                removeLocalMirror(of: team.id, keeping: seen, context: context)
            } else {
                removeLocalMirror(of: team.id, removing: deleted, context: context)
            }
            try? context.save()
            Self.setChangeToken(token, for: team.id)
            lastSync[team.id] = .now
        } catch let error as CKError where error.code == .changeTokenExpired && previous != nil {
            // Too old to continue from: list everything again.
            Self.setChangeToken(nil, for: team.id)
            await sync(team, context: context)
        } catch {
            report(error)
        }
    }

    // MARK: Change tokens

    private static func tokenKey(_ teamID: String) -> String { "teamChangeToken." + teamID }

    static func changeToken(for teamID: String) -> CKServerChangeToken? {
        guard let data = UserDefaults.standard.data(forKey: tokenKey(teamID)) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    static func setChangeToken(_ token: CKServerChangeToken?, for teamID: String) {
        let data = token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        UserDefaults.standard.set(data, forKey: tokenKey(teamID))
    }

    /// Syncs unless it happened in the last half minute (opening folders one after another).
    func syncIfStale(_ team: Team, context: ModelContext) async {
        if let last = lastSync[team.id], Date.now.timeIntervalSince(last) < 30 { return }
        await sync(team, context: context)
    }

    /// Deletes local copies of team records; with `keeping`, only those not in it.
    private func removeLocalMirror(of teamID: String, keeping: Set<String>?, context: ModelContext) {
        func gone(_ recordName: String?) -> Bool { keeping.map { !$0.contains(recordName ?? "") } ?? true }
        for video in (try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            where gone(video.recordName) { deleteLocal(video, context: context) }
        for folder in (try? context.fetch(FetchDescriptor<SharedFolder>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            where gone(folder.recordName) { context.delete(folder) }
        for playlist in (try? context.fetch(FetchDescriptor<SharedPlaylist>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            where gone(playlist.recordName) { context.delete(playlist) }
        for board in ((try? context.fetch(FetchDescriptor<Board>())) ?? []).filter { $0.teamID == teamID }
            where gone(board.teamRecordName) { context.delete(board) }
    }

    private func upsertVideo(_ record: CKRecord, team: Team, names: [String: String], context: ModelContext) {
        let key = "\(team.id)/\(record.recordID.recordName)"
        let video = (try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.key == key })).first)
            ?? {
                let made = SharedVideo(teamID: team.id, recordName: record.recordID.recordName)
                context.insert(made)
                return made
            }()
        video.title = record["title"] as? String ?? ""
        video.kindRaw = record["kind"] as? String ?? SharedVideoKind.clip.rawValue
        video.duration = record["duration"] as? Double ?? 0
        video.recordedAt = record["recordedAt"] as? Date ?? record.creationDate ?? .now
        video.sharedAt = record.creationDate ?? .now
        video.folder = record[CloudConfig.folderField] as? String
        video.markersData = (record["markers"] as? String)?.data(using: .utf8)
        let creator = record.creatorUserRecordID?.recordName ?? ""
        video.sharedBy = creator == CKCurrentUserDefaultName ? String(localized: "You") : (names[creator] ?? "")

        let remote = (record["annotations"] as? String)?.data(using: .utf8)
        if !video.hasLocalEdits {
            video.annotationsData = remote
        }
        video.syncedAnnotationsData = remote

        if video.thumbnailPath == nil, let asset = record["thumbnail"] as? CKAsset, let file = asset.fileURL {
            let relative = "shared/thumbnails/\(UUID().uuidString).jpg"
            let destination = MediaStore.url(for: relative)
            try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? FileManager.default.copyItem(at: file, to: destination)) != nil { video.thumbnailPath = relative }
        }
    }

    private func upsertFolder(_ record: CKRecord, team: Team, context: ModelContext) {
        let key = "\(team.id)/\(record.recordID.recordName)"
        let folder = (try? context.fetch(FetchDescriptor<SharedFolder>(predicate: #Predicate { $0.key == key })).first)
            ?? {
                let made = SharedFolder(teamID: team.id, recordName: record.recordID.recordName)
                context.insert(made)
                return made
            }()
        folder.name = record["name"] as? String ?? ""
        folder.parent = record["parent"] as? String
    }

    private func upsertPlaylist(_ record: CKRecord, team: Team, context: ModelContext) {
        let key = "\(team.id)/\(record.recordID.recordName)"
        let playlist = (try? context.fetch(FetchDescriptor<SharedPlaylist>(predicate: #Predicate { $0.key == key })).first)
            ?? {
                let made = SharedPlaylist(teamID: team.id, recordName: record.recordID.recordName)
                context.insert(made)
                return made
            }()
        playlist.title = record["title"] as? String ?? ""
        playlist.folder = record[CloudConfig.folderField] as? String
        playlist.itemsData = (record["items"] as? String)?.data(using: .utf8)
        playlist.sharedAt = record.creationDate ?? .now
    }

    /// Last write wins: the team's version replaces the local one unless this
    /// device has edits it has not uploaded yet.
    private func upsertBoard(_ record: CKRecord, team: Team, context: ModelContext) {
        let teamID = team.id
        let name: String? = record.recordID.recordName
        let board = ((try? context.fetch(FetchDescriptor<Board>())) ?? [])
            .first { $0.teamID == teamID && $0.teamRecordName == name } ?? {
            let made = Board(title: "")
            made.teamID = team.id
            made.teamRecordName = record.recordID.recordName
            context.insert(made)
            return made
        }()
        board.teamFolder = record[CloudConfig.folderField] as? String
        guard !board.hasUnsyncedTeamEdits else { return }
        board.title = record["title"] as? String ?? ""
        if let json = record["steps"] as? String, let data = json.data(using: .utf8),
           let steps = try? JSONDecoder().decode([[Annotation]].self, from: data) {
            board.steps = steps
        }
        board.layoutRaw = record["layout"] as? String ?? RinkLayout.full.rawValue
        board.playbackSpeed = record["speed"] as? Double ?? 1
        let modified = record.modificationDate ?? .now
        board.updatedAt = modified
        board.teamSyncedAt = modified
    }

    private func participantNames(_ team: Team) async -> [String: String] {
        guard let share = try? await share(for: team) else { return [:] }
        var names: [String: String] = [:]
        for participant in share.participants {
            guard let id = participant.userIdentity.userRecordID?.recordName else { continue }
            let components = participant.userIdentity.nameComponents
            let name = components.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
                ?? participant.userIdentity.lookupInfo?.emailAddress
            if let name, !name.isEmpty { names[id] = name }
        }
        return names
    }

    /// Downloads the video file of a shared video once; later opens use the local copy.
    func download(_ video: SharedVideo, context: ModelContext) async -> Bool {
        if video.isDownloaded { return true }
        guard let team = teams.first(where: { $0.id == video.teamID }) else { return false }
        downloads[video.key] = 0
        defer { downloads[video.key] = nil }
        do {
            let id = CKRecord.ID(recordName: video.recordName, zoneID: team.ref.zoneID)
            let results = try await database(for: team.ref).records(for: [id], desiredKeys: ["video"])
            guard let record = try results[id]?.get(),
                  let asset = record["video"] as? CKAsset, let file = asset.fileURL else { throw CKError(.unknownItem) }
            let relative = "shared/videos/\(UUID().uuidString).mp4"
            let destination = MediaStore.url(for: relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: destination)
            video.localPath = relative
            try? context.save()
            return true
        } catch {
            report(error)
            return false
        }
    }

    func pushAnnotations(of video: SharedVideo) async {
        guard let team = teams.first(where: { $0.id == video.teamID }) else { return }
        let db = database(for: team.ref)
        let id = CKRecord.ID(recordName: video.recordName, zoneID: team.ref.zoneID)
        do {
            let results = try await db.records(for: [id], desiredKeys: ["annotations"])
            guard let record = try results[id]?.get() else { return }
            let json = video.annotationsData.flatMap { String(data: $0, encoding: .utf8) }
            record["annotations"] = json
            _ = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys)
            video.syncedAnnotationsData = video.annotationsData
        } catch {
            report(error)
        }
    }

    func delete(_ video: SharedVideo, context: ModelContext) async {
        guard let team = teams.first(where: { $0.id == video.teamID }) else { return }
        do {
            let id = CKRecord.ID(recordName: video.recordName, zoneID: team.ref.zoneID)
            _ = try await database(for: team.ref).deleteRecord(withID: id)
            deleteLocal(video, context: context)
            try? context.save()
        } catch {
            report(error)
        }
    }

    private func deleteLocal(_ video: SharedVideo, context: ModelContext) {
        MediaStore.remove(video.localPath)
        MediaStore.remove(video.thumbnailPath)
        context.delete(video)
    }

    // MARK: Upload

    /// What to share: a whole match, a clip (window into a match file) or a recorded analysis.
    struct UploadSource {
        var title: String
        var kind: SharedVideoKind
        var fileURL: URL
        var window: ClosedRange<Double>?
        var duration: Double
        var recordedAt: Date
        var annotationsData: Data?
        var thumbnailURL: URL?
        var markers: [TeamMarker] = []
    }

    /// Uploads one video into a folder of the team (nil: the top), showing progress.
    /// Returns the new record's name, or nil if it failed (the banner says why).
    @discardableResult
    func upload(_ source: UploadSource, to team: Team, folder: String? = nil) async -> String? {
        let upload = Upload(title: source.title, teamName: team.name)
        uploads.append(upload)
        return await run(upload.id, source: source, team: team, folder: folder)
    }

    /// Clears error banners of a video about to be tried again.
    func dismissFailedUploads(titled title: String) {
        uploads.removeAll { $0.title == title && $0.error != nil }
    }

    func dismissUpload(_ id: UUID) {
        uploads.removeAll { $0.id == id }
    }

    private func setUpload(_ id: UUID, _ change: (inout Upload) -> Void) {
        guard let index = uploads.firstIndex(where: { $0.id == id }) else { return }
        change(&uploads[index])
    }

    private func run(_ id: UUID, source: UploadSource, team: Team, folder: String?) async -> String? {
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        do {
            var file = source.fileURL
            if let window = source.window {
                file = try await Self.export(source.fileURL, window: window)
                temporary = file
            }
            let record = CKRecord(recordType: CloudConfig.RecordType.video,
                                  recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: team.ref.zoneID))
            record["title"] = source.title
            record["kind"] = source.kind.rawValue
            record["duration"] = source.duration
            record["recordedAt"] = source.recordedAt
            record["annotations"] = source.annotationsData.flatMap { String(data: $0, encoding: .utf8) }
            record[CloudConfig.folderField] = folder
            if let markers = TeamMarker.encode(source.markers) { record["markers"] = String(data: markers, encoding: .utf8) }
            record["video"] = CKAsset(fileURL: file)
            if let thumbnailURL = source.thumbnailURL { record["thumbnail"] = CKAsset(fileURL: thumbnailURL) }

            try await save(record, in: database(for: team.ref)) { [weak self] progress in
                Task { @MainActor in self?.setUpload(id) { $0.progress = progress } }
            }
            setUpload(id) { $0.progress = 1 }
            Task {
                try? await Task.sleep(for: .seconds(2))
                dismissUpload(id)
            }
            return record.recordID.recordName
        } catch {
            setUpload(id) { $0.error = Self.message(for: error) }
            return nil
        }
    }

    private func save(_ record: CKRecord, in db: CKDatabase,
                      progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let operation = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
            operation.qualityOfService = .userInitiated
            operation.perRecordProgressBlock = { _, value in progress(value) }
            operation.modifyRecordsResultBlock = { result in
                switch result {
                case .success: continuation.resume()
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
            db.add(operation)
        }
    }

    /// Writes a time window of a video to its own MP4 without re-encoding.
    nonisolated static func export(_ url: URL, window: ClosedRange<Double>) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw CKError(.internalError)
        }
        let output = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        session.outputURL = output
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: window.lowerBound, preferredTimescale: 600),
            end: CMTime(seconds: window.upperBound, preferredTimescale: 600)
        )
        nonisolated(unsafe) let exporter = session
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            exporter.exportAsynchronously { continuation.resume() }
        }
        if let error = session.error { throw error }
        return output
    }

    // MARK: Errors

    func report(_ error: Error) {
        lastError = Self.message(for: error)
    }

    enum TeamError: LocalizedError {
        case noShare
        var errorDescription: String? {
            String(localized: "Only the coach who created the team can invite others.")
        }
    }

    /// A sentence for the coach instead of CloudKit's technical text.
    static func message(for error: Error) -> String {
        guard var ck = error as? CKError else { return error.localizedDescription }
        // A batch failure: explain the first real error inside it.
        if ck.code == .partialFailure, let inner = ck.partialErrorsByItemID?.values.first as? CKError { ck = inner }
        switch ck.code {
        case .networkUnavailable, .networkFailure:
            return String(localized: "No internet connection. Try again when you are online.")
        case .quotaExceeded:
            return String(localized: "The team owner's iCloud storage is full.")
        case .notAuthenticated:
            return String(localized: "Sign in to iCloud in Settings to use teams.")
        case .permissionFailure:
            return String(localized: "You do not have permission to change this team.")
        case .limitExceeded, .assetFileModified:
            return String(localized: "The video is too large to share. Share a shorter clip.")
        case .unknownItem, .zoneNotFound, .userDeletedZone:
            return String(localized: "This team no longer exists in iCloud. Pull down the sidebar to refresh, or create a new team.")
        case .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost:
            return String(localized: "iCloud is busy right now. Try again in a moment.")
        case .participantMayNeedVerification, .alreadyShared, .tooManyParticipants:
            return String(localized: "The invitation could not be prepared. Try again in a moment.")
        case .managedAccountRestricted:
            return String(localized: "This Apple Account cannot use iCloud sharing.")
        default:
            return String(localized: "iCloud could not complete the request. Check that you are signed in to iCloud and try again.")
        }
    }
}

extension TeamStore.UploadSource {
    /// Builds the upload for anything the library shows. Returns nil if the file is missing.
    @MainActor
    init?(_ item: any Analyzable) {
        guard let url = item.mediaURL else { return nil }
        switch item {
        case let match as Match:
            self.init(title: match.title, kind: .match, fileURL: url, window: nil, duration: match.duration,
                      recordedAt: match.date, annotationsData: match.annotationsData,
                      thumbnailURL: match.thumbnailPath.map(MediaStore.url(for:)),
                      markers: TeamMarker.from(match.markers, window: nil))
        case let clip as Clip:
            self.init(title: ExportCenter.exportTitle(for: clip), kind: clip.kind == .analysis ? .analysis : .clip,
                      fileURL: url, window: clip.playWindow, duration: clip.duration,
                      recordedAt: clip.match?.date ?? clip.createdAt, annotationsData: clip.annotationsData,
                      thumbnailURL: (clip.thumbnailPath ?? clip.match?.thumbnailPath).map(MediaStore.url(for:)),
                      markers: clip.videoPath == nil ? TeamMarker.from(clip.match?.markers ?? [], window: clip.playWindow) : [])
        default:
            return nil
        }
    }
}
