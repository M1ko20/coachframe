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

    @ObservationIgnored private var _container: CKContainer?
    /// Created on first use, so the app runs (without teams) even where iCloud is not set up.
    private var container: CKContainer {
        if let _container { return _container }
        let made = CKContainer(identifier: CloudConfig.containerID)
        _container = made
        return made
    }

    private func database(for ref: TeamRef) -> CKDatabase {
        ref.isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
    }

    // MARK: Teams

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            switch try await container.accountStatus() {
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
                found.append(Team(ref: ref, name: await teamName(ref) ?? String(localized: "Team")))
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
        let (results, _) = try await db.modifyRecords(saving: [teamRecord, share], deleting: [])
        for result in results.values { _ = try result.get() }

        let team = Team(ref: TeamRef(zoneName: zone.zoneID.zoneName, ownerName: zone.zoneID.ownerName, isOwner: true),
                        name: name)
        teams.append(team)
        teams.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return team
    }

    func share(for team: Team) async throws -> CKShare {
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: team.ref.zoneID)
        guard let share = try await database(for: team.ref).record(for: id) as? CKShare else {
            throw CKError(.unknownItem)
        }
        return share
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
            let teamID = team.id
            let local = (try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            for video in local { deleteLocal(video, context: context) }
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

    // MARK: Videos

    /// Mirrors the team's videos into SwiftData (metadata, poster, drawings).
    /// Video files are not downloaded here.
    func syncVideos(of team: Team, context: ModelContext) async {
        let db = database(for: team.ref)
        let names = await participantNames(team)
        do {
            var token: CKServerChangeToken?
            var seen = Set<String>()
            repeat {
                let changes = try await db.recordZoneChanges(
                    inZoneWith: team.ref.zoneID, since: token,
                    desiredKeys: ["title", "kind", "duration", "recordedAt", "annotations", "thumbnail"],
                    resultsLimit: nil
                )
                for (id, result) in changes.modificationResultsByID {
                    guard let record = try? result.get().record,
                          record.recordType == CloudConfig.RecordType.video else { continue }
                    seen.insert(id.recordName)
                    upsert(record, team: team, names: names, context: context)
                }
                token = changes.changeToken
                if !changes.moreComing { break }
            } while true

            let teamID = team.id
            let local = (try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            for video in local where !seen.contains(video.recordName) { deleteLocal(video, context: context) }
            try? context.save()
        } catch {
            report(error)
        }
    }

    private func upsert(_ record: CKRecord, team: Team, names: [String: String], context: ModelContext) {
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
    }

    func upload(_ source: UploadSource, to team: Team) {
        let upload = Upload(title: source.title, teamName: team.name)
        uploads.append(upload)
        Task { await run(upload.id, source: source, team: team) }
    }

    func dismissUpload(_ id: UUID) {
        uploads.removeAll { $0.id == id }
    }

    private func setUpload(_ id: UUID, _ change: (inout Upload) -> Void) {
        guard let index = uploads.firstIndex(where: { $0.id == id }) else { return }
        change(&uploads[index])
    }

    private func run(_ id: UUID, source: UploadSource, team: Team) async {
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
            record["video"] = CKAsset(fileURL: file)
            if let thumbnailURL = source.thumbnailURL { record["thumbnail"] = CKAsset(fileURL: thumbnailURL) }

            try await save(record, in: database(for: team.ref)) { [weak self] progress in
                Task { @MainActor in self?.setUpload(id) { $0.progress = progress } }
            }
            setUpload(id) { $0.progress = 1 }
            try? await Task.sleep(for: .seconds(2))
            dismissUpload(id)
        } catch {
            setUpload(id) { $0.error = Self.message(for: error) }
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

    private func report(_ error: Error) {
        lastError = Self.message(for: error)
    }

    static func message(for error: Error) -> String {
        guard let ck = error as? CKError else { return error.localizedDescription }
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
        default:
            return ck.localizedDescription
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
                      thumbnailURL: match.thumbnailPath.map(MediaStore.url(for:)))
        case let clip as Clip:
            self.init(title: ExportCenter.exportTitle(for: clip), kind: clip.kind == .analysis ? .analysis : .clip,
                      fileURL: url, window: clip.playWindow, duration: clip.duration,
                      recordedAt: clip.match?.date ?? clip.createdAt, annotationsData: clip.annotationsData,
                      thumbnailURL: (clip.thumbnailPath ?? clip.match?.thumbnailPath).map(MediaStore.url(for:)))
        default:
            return nil
        }
    }
}
