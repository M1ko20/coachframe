import CloudKit
import SwiftData
import UIKit

/// Anything in the own library that can be shared to a team.
enum ShareItem: Identifiable {
    case match(Match)
    case clip(Clip)
    case board(Board)
    case playlist(Playlist)
    /// A clip folder of the library (the clips of one match), shared as a folder.
    case clips(title: String, [Clip])

    var id: String {
        switch self {
        case .match(let match): "match-\(match.id)"
        case .clip(let clip): "clip-\(clip.id)"
        case .board(let board): "board-\(board.id)"
        case .playlist(let playlist): "playlist-\(playlist.id)"
        case .clips(let title, let clips): "clips-\(title)-\(clips.count)"
        }
    }

    var title: String {
        switch self {
        case .match(let match): match.title
        case .clip(let clip): clip.title
        case .board(let board): board.title
        case .playlist(let playlist): playlist.title
        case .clips(let title, _): title
        }
    }
}

/// Something inside a team, for moving and deleting.
enum TeamItem {
    case folder(SharedFolder)
    case video(SharedVideo)
    case board(Board)
    case playlist(SharedPlaylist)

    var recordName: String? {
        switch self {
        case .folder(let folder): folder.recordName
        case .video(let video): video.recordName
        case .board(let board): board.teamRecordName
        case .playlist(let playlist): playlist.recordName
        }
    }

    var teamID: String? {
        switch self {
        case .folder(let folder): folder.teamID
        case .video(let video): video.teamID
        case .board(let board): board.teamID
        case .playlist(let playlist): playlist.teamID
        }
    }
}

extension TeamMarker {
    /// A match's markers for a video of it; with a window, only those inside it, relative to its start.
    static func from(_ markers: [Marker], window: ClosedRange<Double>?) -> [TeamMarker] {
        markers.compactMap { marker in
            if let window, !window.contains(marker.time) { return nil }
            let name = MarkerCatalog.shared.type(id: marker.kindRaw)?.name ?? marker.name ?? ""
            return TeamMarker(time: marker.time - (window?.lowerBound ?? 0), kind: marker.kindRaw, name: name)
        }
        .sorted { $0.time < $1.time }
    }
}

extension TeamStore {
    // MARK: Sharing from the library

    /// Shares an item into a folder of the team (nil: the top). A playlist or a
    /// clip folder becomes a folder of its own with its clips in it.
    func share(_ item: ShareItem, to team: Team, folder: String?, context: ModelContext) async {
        switch item {
        case .match(let match):
            if let source = UploadSource(match) { await upload(source, to: team, folder: folder) }
        case .clip(let clip):
            if let source = UploadSource(clip) { await upload(source, to: team, folder: folder) }
        case .board(let board):
            await upload(board, to: team, folder: folder)
        case .clips(let title, let clips):
            guard let created = await createFolder(named: title, in: folder, team: team, context: context) else { return }
            for clip in clips {
                if let source = UploadSource(clip) { await upload(source, to: team, folder: created.recordName) }
            }
            await sync(team, context: context)
        case .playlist(let playlist):
            let all = (try? context.fetch(FetchDescriptor<Clip>())) ?? []
            let clips = playlist.clips(from: all)
            guard let created = await createFolder(named: playlist.title, in: folder, team: team, context: context) else { return }
            var items: [String] = []
            for clip in clips {
                guard let source = UploadSource(clip) else { continue }
                // One more try for a clip that failed (a dropped connection); the playlist is made with what got there.
                var name = await upload(source, to: team, folder: created.recordName)
                if name == nil {
                    dismissFailedUploads(titled: source.title)
                    name = await upload(source, to: team, folder: created.recordName)
                }
                if let name { items.append(name) }
            }
            let record = CKRecord(recordType: CloudConfig.RecordType.playlist,
                                  recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: team.ref.zoneID))
            record["title"] = playlist.title
            record[CloudConfig.folderField] = created.recordName
            record["items"] = String(data: (try? JSONEncoder().encode(items)) ?? Data("[]".utf8), encoding: .utf8)
            do {
                _ = try await database(for: team.ref).save(record)
            } catch {
                report(error)
            }
            await sync(team, context: context)
        }
    }

    /// A board is small: its drawings travel in the record, no file.
    private func upload(_ board: Board, to team: Team, folder: String?) async {
        let record = CKRecord(recordType: CloudConfig.RecordType.board,
                              recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: team.ref.zoneID))
        fill(record, from: board)
        record[CloudConfig.folderField] = folder
        do {
            _ = try await database(for: team.ref).save(record)
        } catch {
            report(error)
        }
    }

    private func fill(_ record: CKRecord, from board: Board) {
        record["title"] = board.title
        record["steps"] = String(data: (try? JSONEncoder().encode(board.steps)) ?? Data("[[]]".utf8), encoding: .utf8)
        record["layout"] = board.layoutRaw
        record["speed"] = board.playbackSpeed
    }

    /// Uploads a team board's edits. Last write wins.
    func push(_ board: Board) async {
        guard board.hasUnsyncedTeamEdits, let teamID = board.teamID, let name = board.teamRecordName,
              let team = teams.first(where: { $0.id == teamID }) else { return }
        let edited = board.updatedAt
        do {
            try await update(name, in: team) { self.fill($0, from: board) }
            board.teamSyncedAt = edited
        } catch {
            report(error)
        }
    }

    // MARK: Folders

    @discardableResult
    func createFolder(named name: String, in parent: String?, team: Team, context: ModelContext) async -> SharedFolder? {
        let record = CKRecord(recordType: CloudConfig.RecordType.folder,
                              recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: team.ref.zoneID))
        record["name"] = name
        record["parent"] = parent
        do {
            _ = try await database(for: team.ref).save(record)
            let folder = SharedFolder(teamID: team.id, recordName: record.recordID.recordName)
            folder.name = name
            folder.parent = parent
            context.insert(folder)
            try? context.save()
            return folder
        } catch {
            report(error)
            return nil
        }
    }

    func rename(_ folder: SharedFolder, to name: String, context: ModelContext) async {
        guard let team = teams.first(where: { $0.id == folder.teamID }) else { return }
        do {
            try await update(folder.recordName, in: team) { $0["name"] = name }
            folder.name = name
            try? context.save()
        } catch {
            report(error)
        }
    }

    /// Moves anything (a folder too) into another folder of the same team.
    func move(_ item: TeamItem, to destination: String?, context: ModelContext) async {
        guard let teamID = item.teamID, let name = item.recordName,
              let team = teams.first(where: { $0.id == teamID }) else { return }
        if case .folder(let folder) = item {
            // Not into itself or a folder inside it.
            let inside = Self.descendants(of: folder.recordName, in: folders(of: teamID, context: context))
            if destination == folder.recordName || inside.contains(destination ?? "") { return }
        }
        do {
            var field = CloudConfig.folderField
            if case .folder = item { field = "parent" }
            try await update(name, in: team) { $0[field] = destination }
            switch item {
            case .folder(let folder): folder.parent = destination
            case .video(let video): video.folder = destination
            case .board(let board): board.teamFolder = destination
            case .playlist(let playlist): playlist.folder = destination
            }
            try? context.save()
        } catch {
            report(error)
        }
    }

    /// Deletes for everyone; a folder with everything in it.
    func delete(_ item: TeamItem, context: ModelContext) async {
        guard let teamID = item.teamID, let name = item.recordName,
              let team = teams.first(where: { $0.id == teamID }) else { return }
        var names = [name]
        if case .folder = item {
            let inside = Self.descendants(of: name, in: folders(of: teamID, context: context))
            let all = inside.union([name])
            names += Array(inside)
            names += ((try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.teamID == teamID }))) ?? [])
                .filter { all.contains($0.folder ?? "") }.map(\.recordName)
            names += ((try? context.fetch(FetchDescriptor<SharedPlaylist>(predicate: #Predicate { $0.teamID == teamID }))) ?? [])
                .filter { all.contains($0.folder ?? "") }.map(\.recordName)
            names += (((try? context.fetch(FetchDescriptor<Board>())) ?? []).filter { $0.teamID == teamID })
                .filter { all.contains($0.teamFolder ?? "") }.compactMap(\.teamRecordName)
        }
        do {
            let ids = names.map { CKRecord.ID(recordName: $0, zoneID: team.ref.zoneID) }
            // CloudKit takes at most 400 changes per request.
            for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
                let batch = Array(ids[start..<min(start + Self.batchSize, ids.count)])
                _ = try await database(for: team.ref).modifyRecords(saving: [], deleting: batch)
                removeLocalMirror(of: teamID, removing: Set(batch.map(\.recordName)), context: context)
            }
            try? context.save()
        } catch {
            report(error)
        }
    }

    /// Records per delete request (CloudKit's limit is 400).
    nonisolated static let batchSize = 350

    func folders(of teamID: String, context: ModelContext) -> [SharedFolder] {
        (try? context.fetch(FetchDescriptor<SharedFolder>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
    }

    /// Record names of every folder inside `folder`, at any depth.
    nonisolated static func descendants(of folder: String, parents: [String: String?]) -> Set<String> {
        var result = Set<String>()
        var frontier = [folder]
        while let current = frontier.popLast() {
            for (name, parent) in parents where parent == current && !result.contains(name) {
                result.insert(name)
                frontier.append(name)
            }
        }
        return result
    }

    static func descendants(of folder: String, in folders: [SharedFolder]) -> Set<String> {
        descendants(of: folder, parents: Dictionary(folders.map { ($0.recordName, $0.parent) }, uniquingKeysWith: { a, _ in a }))
    }

    func removeLocalMirror(of teamID: String, removing names: Set<String>, context: ModelContext) {
        for video in (try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            where names.contains(video.recordName) {
            MediaStore.remove(video.localPath)
            MediaStore.remove(video.thumbnailPath)
            context.delete(video)
        }
        for folder in folders(of: teamID, context: context) where names.contains(folder.recordName) { context.delete(folder) }
        for playlist in (try? context.fetch(FetchDescriptor<SharedPlaylist>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
            where names.contains(playlist.recordName) { context.delete(playlist) }
        for board in ((try? context.fetch(FetchDescriptor<Board>())) ?? []).filter { $0.teamID == teamID }
            where names.contains(board.teamRecordName ?? "") { context.delete(board) }
    }

    /// Reads a record, changes it and saves only the changed fields.
    private func update(_ recordName: String, in team: Team, change: (CKRecord) -> Void) async throws {
        let db = database(for: team.ref)
        let id = CKRecord.ID(recordName: recordName, zoneID: team.ref.zoneID)
        let record = try await db.record(for: id)
        change(record)
        let (results, _) = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys)
        for result in results.values { _ = try result.get() }
    }

    // MARK: Save to my library

    /// Makes an own copy of a team video: a whole match (with its markers) or a clip.
    @discardableResult
    func saveToLibrary(_ video: SharedVideo, context: ModelContext) async -> Clip? {
        guard await download(video, context: context), let source = video.mediaURL else { return nil }
        do {
            let path = try MediaStore.importVideo(from: source)
            let thumbnail = await MediaStore.makeThumbnail(for: MediaStore.url(for: path), at: min(1, video.duration / 2))
            if video.kind == .match {
                let match = Match(title: video.title, videoPath: path, duration: video.duration, source: .imported,
                                  date: video.recordedAt)
                match.annotationsData = video.annotationsData
                match.thumbnailPath = thumbnail
                context.insert(match)
                for marker in video.markers {
                    let type = MarkerCatalog.shared.type(id: marker.kind)
                        ?? MarkerType(id: marker.kind, customName: marker.name, symbol: "flag")
                    context.insert(Marker(match: match, time: marker.time, type: type))
                }
                try? context.save()
                return nil
            }
            let clip = Clip(title: video.title, match: nil, videoPath: path, start: 0, end: video.duration,
                            kind: video.kind == .analysis ? .analysis : .clip)
            clip.annotationsData = video.annotationsData
            clip.thumbnailPath = thumbnail
            context.insert(clip)
            try? context.save()
            return clip
        } catch {
            report(error)
            return nil
        }
    }

    func saveToLibrary(_ board: Board, context: ModelContext) {
        let copy = Board(title: board.title)
        copy.steps = board.steps
        copy.layoutRaw = board.layoutRaw
        copy.playbackSpeed = board.playbackSpeed
        context.insert(copy)
        try? context.save()
    }

    /// The playlist and its videos as own clips and an own playlist.
    func saveToLibrary(_ playlist: SharedPlaylist, context: ModelContext) async {
        let videos = videos(of: playlist, context: context)
        var clips: [Clip] = []
        for video in videos {
            if let clip = await saveToLibrary(video, context: context) { clips.append(clip) }
        }
        let own = Playlist(title: playlist.title)
        own.add(clips)
        context.insert(own)
        try? context.save()
    }

    /// The playlist's videos that still exist, in order.
    func videos(of playlist: SharedPlaylist, context: ModelContext) -> [SharedVideo] {
        let teamID = playlist.teamID
        let all = (try? context.fetch(FetchDescriptor<SharedVideo>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
        let byName = Dictionary(all.map { ($0.recordName, $0) }, uniquingKeysWith: { a, _ in a })
        return playlist.items.compactMap { byName[$0] }
    }
}

#if DEBUG
extension TeamStore {
    static let demoOwner = "debug-demo"

    /// A local-only team with nested folders, a video, a board and a playlist.
    func debugDemoTeam(context: ModelContext) -> Team? {
        // Names in the language of the screenshot being taken.
        let cs = Locale.preferredLanguages.first?.hasPrefix("cs") ?? false
        func t(_ czech: String, _ english: String) -> String { cs ? czech : english }
        let team = Team(ref: TeamRef(zoneName: "team-demo", ownerName: Self.demoOwner, isOwner: true), name: t("A-tým", "First team"))
        debugInstall(team)
        let teamID = team.id
        let existing = (try? context.fetch(FetchDescriptor<SharedFolder>(predicate: #Predicate { $0.teamID == teamID }))) ?? []
        guard existing.isEmpty else { return team }

        func folder(_ name: String, in parent: String?) -> SharedFolder {
            let made = SharedFolder(teamID: teamID, recordName: UUID().uuidString)
            made.name = name
            made.parent = parent
            context.insert(made)
            return made
        }
        let matches = folder(t("Zápasy", "Matches"), in: nil)
        let final = folder(t("Finále vs. Tatran", "Final vs. Tigers"), in: matches.recordName)
        _ = folder(t("Přesilovky", "Power plays"), in: nil)
        _ = folder(t("Tréninky", "Practice"), in: nil)
        FolderFavorites.shared.toggle(final)

        let match = (try? context.fetch(FetchDescriptor<Match>()))?.first
        var names: [String] = []
        for (title, kind) in [(t("Finále – celý zápas", "Final – full match"), SharedVideoKind.match), (t("Gól na 2:1", "Goal for 2:1"), .clip), (t("Chyba v obraně", "Defensive mistake"), .clip)] {
            let video = SharedVideo(teamID: teamID, recordName: UUID().uuidString)
            video.title = title
            video.kindRaw = kind.rawValue
            video.duration = kind == .match ? (match?.duration ?? 600) : 12
            video.thumbnailPath = match?.thumbnailPath
            video.sharedBy = "Petr Novák"
            video.localPath = match?.videoPath
            video.markersData = TeamMarker.encode([TeamMarker(time: 5, kind: MarkerKind.goalFor.rawValue, name: t("Gól", "Goal"))])
            context.insert(video)
            names.append(video.recordName)
        }
        let board = Board(title: t("Přesilovka 5 na 4", "Power play 5 on 4"))
        board.steps = DebugSeed.demoBoardSteps
        board.teamID = teamID
        board.teamRecordName = UUID().uuidString
        board.teamSyncedAt = board.updatedAt
        context.insert(board)
        let playlist = SharedPlaylist(teamID: teamID, recordName: UUID().uuidString)
        playlist.title = t("Porada před finále", "Meeting before the final")
        playlist.items = Array(names.dropFirst())
        context.insert(playlist)
        try? context.save()
        return team
    }
}
#endif
