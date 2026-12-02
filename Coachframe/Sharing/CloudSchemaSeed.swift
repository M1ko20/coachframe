#if DEBUG
import CloudKit
import os

extension TeamStore {
    /// `-cloudSchemaSeed YES` (signed build on a device): writes one record of every type
    /// with every field into a temporary team, so the Development schema has all of them
    /// before it is deployed to Production. The team is deleted again; the schema stays.
    func debugSeedCloudSchema() async {
        let log = Logger(subsystem: "cz.mikolas.coachframe", category: "schema")
        do {
            let team = try await createTeam(named: "Schema seed")
            let zone = team.ref.zoneID
            func record(_ type: String) -> CKRecord {
                CKRecord(recordType: type, recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: zone))
            }
            let file = FileManager.default.temporaryDirectory.appending(path: "schema-seed.bin")
            try Data("seed".utf8).write(to: file)

            let parent = record(CloudConfig.RecordType.folder)
            parent["name"] = "Parent"
            parent["parent"] = nil as String?
            let folder = record(CloudConfig.RecordType.folder)
            folder["name"] = "Folder"
            folder["parent"] = parent.recordID.recordName

            let video = record(CloudConfig.RecordType.video)
            video["title"] = "Video"
            video["kind"] = SharedVideoKind.clip.rawValue
            video["duration"] = 1.0
            video["recordedAt"] = Date.now
            video["annotations"] = "[]"
            video[CloudConfig.folderField] = folder.recordID.recordName
            video["markers"] = "[]"
            video["video"] = CKAsset(fileURL: file)
            video["thumbnail"] = CKAsset(fileURL: file)

            let board = record(CloudConfig.RecordType.board)
            board["title"] = "Board"
            board["steps"] = "[[]]"
            board["layout"] = RinkLayout.full.rawValue
            board["speed"] = 1.0
            board[CloudConfig.folderField] = folder.recordID.recordName

            let playlist = record(CloudConfig.RecordType.playlist)
            playlist["title"] = "Playlist"
            playlist["items"] = "[\"\(video.recordID.recordName)\"]"
            playlist[CloudConfig.folderField] = folder.recordID.recordName

            let db = container.privateCloudDatabase
            let (results, _) = try await db.modifyRecords(saving: [parent, folder, video, board, playlist], deleting: [])
            for result in results.values { _ = try result.get() }
            log.notice("SCHEMA SEED OK: Team, Folder, Video, Board, Playlist saved")
            print("SCHEMA SEED OK")

            _ = try await db.modifyRecordZones(saving: [], deleting: [zone])
            print("SCHEMA SEED CLEANED UP")
        } catch {
            log.error("SCHEMA SEED FAILED: \(error.localizedDescription, privacy: .public)")
            print("SCHEMA SEED FAILED: \(error)")
        }
    }
}
#endif
