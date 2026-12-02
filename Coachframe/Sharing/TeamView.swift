import CloudKit
import SwiftData
import SwiftUI
import UIKit

/// One folder of a team (nil: its top level): subfolders first, then videos,
/// boards and playlists. Coaches invite others from the top level.
struct TeamView: View {
    let team: TeamStore.Team
    let folder: SharedFolder?
    @Binding var open: OpenItem?
    @Binding var openBoard: Board?

    @Environment(\.modelContext) private var context
    @Query private var allFolders: [SharedFolder]
    @Query private var allVideos: [SharedVideo]
    @Query private var allBoards: [Board]
    @Query private var allPlaylists: [SharedPlaylist]
    @State private var store = TeamStore.shared
    @State private var favorites = FolderFavorites.shared
    @State private var search = ""
    @State private var confirmsRemove = false
    @State private var naming: FolderNaming?
    @State private var moving: MoveRequest?
    @State private var deleting: DeleteRequest?

    struct FolderNaming: Identifiable {
        let id = UUID()
        var folder: SharedFolder?
        var name: String
    }

    struct MoveRequest: Identifiable {
        let id = UUID()
        let item: TeamItem
        let excluding: String?
    }

    struct DeleteRequest: Identifiable {
        let id = UUID()
        let item: TeamItem
        let title: String
    }

    init(team: TeamStore.Team, folder: SharedFolder? = nil, open: Binding<OpenItem?>, openBoard: Binding<Board?>) {
        self.team = team
        self.folder = folder
        _open = open
        _openBoard = openBoard
        // Only plain comparisons in the predicates: iOS 17 SwiftData loops on optional ones.
        // The folder is picked out in code.
        let teamID = team.id
        _allFolders = Query(filter: #Predicate<SharedFolder> { $0.teamID == teamID }, sort: \SharedFolder.name)
        _allVideos = Query(filter: #Predicate<SharedVideo> { $0.teamID == teamID },
                           sort: \SharedVideo.sharedAt, order: .reverse)
        _allBoards = Query(sort: \Board.updatedAt, order: .reverse)
        _allPlaylists = Query(filter: #Predicate<SharedPlaylist> { $0.teamID == teamID },
                              sort: \SharedPlaylist.sharedAt, order: .reverse)
    }

    private var here: String? { folder?.recordName }
    private var folders: [SharedFolder] { allFolders.filter { $0.parent == here } }
    private var videos: [SharedVideo] { allVideos.filter { $0.folder == here } }
    private var boards: [Board] { allBoards.filter { $0.teamID == team.id && $0.teamFolder == here } }
    private var playlists: [SharedPlaylist] { allPlaylists.filter { $0.folder == here } }

    private var isEmpty: Bool { folders.isEmpty && videos.isEmpty && boards.isEmpty && playlists.isEmpty }

    private func matches(_ text: String) -> Bool { search.isEmpty || text.localizedStandardContains(search) }

    var body: some View {
        Group {
            if isEmpty {
                EmptyLibrary(message: "Share matches, clips, boards or playlists here from the library.") {
                    Button("New folder") { naming = FolderNaming(name: "") }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        let shownFolders = folders.filter { matches($0.name) }
                        if !shownFolders.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 360), spacing: Theme.Space.m)],
                                      alignment: .leading, spacing: Theme.Space.m) {
                                ForEach(shownFolders) { folderTile($0) }
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 360), spacing: Theme.Space.l)],
                                  alignment: .leading, spacing: Theme.Space.xl) {
                            ForEach(videos.filter { matches($0.title) || matches($0.sharedBy) }) { videoTile($0) }
                            ForEach(boards.filter { matches($0.title) }) { boardTile($0) }
                            ForEach(playlists.filter { matches($0.title) }) { playlistTile($0) }
                        }
                    }
                    .padding(Theme.Space.xl)
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle(folder?.name ?? team.name)
        .modifier(SearchAtTop(isTop: folder == nil, text: $search))
        .refreshable { await store.sync(team, context: context) }
        .task(id: team.id) { await store.syncIfStale(team, context: context) }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { naming = FolderNaming(name: "") } label: {
                    Label("New folder", systemImage: "folder.badge.plus")
                }
                if folder == nil {
                    Button { Task { await invite() } } label: {
                        Label("Invite coaches", systemImage: "person.badge.plus")
                    }
                    Menu {
                        Button(role: .destructive) { confirmsRemove = true } label: {
                            team.ref.isOwner
                                ? Label("Delete team", systemImage: "trash")
                                : Label("Leave team", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                } else if let folder {
                    Button { favorites.toggle(folder) } label: {
                        Label(favorites.contains(folder) ? "Remove from favourites" : "Add to favourites",
                              systemImage: favorites.contains(folder) ? "star.fill" : "star")
                    }
                }
            }
        }
        .alert(naming?.folder == nil ? "New folder" : "Rename",
               isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: Binding(get: { naming?.name ?? "" }, set: { naming?.name = $0 }))
            Button("Cancel", role: .cancel) { naming = nil }
            Button(naming?.folder == nil ? "Create" : "Save") { commitNaming() }
        }
        .sheet(item: $moving) { request in
            TeamFolderPicker(fixedTeam: team, actionTitle: "Move here", excluding: request.excluding) { _, destination in
                Task { await store.move(request.item, to: destination, context: context) }
            }
        }
        .confirmationDialog(deleting.map { Text("Delete \($0.title) for everyone?") } ?? Text(verbatim: ""),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete for everyone", role: .destructive) {
                if let item = deleting?.item { Task { await store.delete(item, context: context) } }
            }
        } message: {
            if case .folder = deleting?.item {
                Text("Everything in the folder is deleted too.")
            }
        }
        .confirmationDialog(team.ref.isOwner ? "Delete the team for everyone?" : "Leave the team?",
                            isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button(team.ref.isOwner ? "Delete team" : "Leave team", role: .destructive) {
                Task { await store.remove(team, context: context) }
            }
        } message: {
            Text(team.ref.isOwner
                 ? "All videos in the team are deleted from iCloud."
                 : "Videos stay in the team for the other coaches.")
        }
    }

    // MARK: Tiles

    private func folderTile(_ item: SharedFolder) -> some View {
        NavigationLink(value: TeamRoute.folder(teamID: team.id, recordName: item.recordName)) {
            FolderRow(name: item.name, isFavorite: favorites.contains(item))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { favorites.toggle(item) } label: {
                favorites.contains(item)
                    ? Label("Remove from favourites", systemImage: "star.slash")
                    : Label("Add to favourites", systemImage: "star")
            }
            Button { naming = FolderNaming(folder: item, name: item.name) } label: {
                Label("Rename", systemImage: "pencil")
            }
            moveButton(.folder(item), excluding: item.recordName)
            deleteButton(.folder(item), title: item.name)
        }
    }

    private func videoTile(_ video: SharedVideo) -> some View {
        Button { Task { await openVideo(video) } } label: {
            VideoTile(
                title: video.title,
                thumbnailURL: video.thumbnailPath.map(MediaStore.url(for:)),
                duration: video.duration,
                subtitle: subtitle(for: video),
                progress: store.downloads[video.key]
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { Task { _ = await store.saveToLibrary(video, context: context) } } label: {
                Label("Save to my library", systemImage: "square.and.arrow.down")
            }
            if video.isDownloaded { ExportButton(item: video) }
            moveButton(.video(video))
            deleteButton(.video(video), title: video.title)
        }
    }

    private func boardTile(_ board: Board) -> some View {
        Button { openBoard = board } label: { BoardTile(board: board) }
            .buttonStyle(.plain)
            .contextMenu {
                Button { store.saveToLibrary(board, context: context) } label: {
                    Label("Save to my library", systemImage: "square.and.arrow.down")
                }
                moveButton(.board(board))
                deleteButton(.board(board), title: board.title)
            }
    }

    private func playlistTile(_ playlist: SharedPlaylist) -> some View {
        NavigationLink(value: TeamRoute.playlist(key: playlist.key)) {
            PlaylistTile(title: playlist.title, count: playlist.items.count)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { Task { await store.saveToLibrary(playlist, context: context) } } label: {
                Label("Save to my library", systemImage: "square.and.arrow.down")
            }
            moveButton(.playlist(playlist))
            deleteButton(.playlist(playlist), title: playlist.title)
        }
    }

    private func moveButton(_ item: TeamItem, excluding: String? = nil) -> some View {
        Button { moving = MoveRequest(item: item, excluding: excluding) } label: {
            Label("Move to folder", systemImage: "folder")
        }
    }

    private func deleteButton(_ item: TeamItem, title: String) -> some View {
        Button(role: .destructive) { deleting = DeleteRequest(item: item, title: title) } label: {
            Label("Delete for everyone", systemImage: "trash")
        }
    }

    // MARK: Actions

    private func commitNaming() {
        guard let naming else { return }
        self.naming = nil
        let name = naming.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Task {
            if let existing = naming.folder {
                await store.rename(existing, to: name, context: context)
            } else {
                await store.createFolder(named: name, in: folder?.recordName, team: team, context: context)
            }
        }
    }

    private func subtitle(for video: SharedVideo) -> String {
        let date = video.recordedAt.formatted(date: .abbreviated, time: .omitted)
        return video.sharedBy.isEmpty ? date : "\(video.sharedBy) · \(date)"
    }

    private func openVideo(_ video: SharedVideo) async {
        guard store.downloads[video.key] == nil else { return }
        if await store.download(video, context: context) {
            open = .shared(video)
        }
    }

    private func invite() async {
        do {
            let share = try await store.share(for: team)
            CloudSharingPresenter.present(share: share, container: CKContainer(identifier: CloudConfig.containerID))
        } catch {
            store.lastError = TeamStore.message(for: error)
        }
    }
}

/// Places inside a team, pushed by value. The destination is declared once, at
/// the root of the detail stack (`RootView`): per-level destinations loop on iOS 17.
enum TeamRoute: Hashable {
    case folder(teamID: String, recordName: String)
    case playlist(key: String)
}

/// Search only on a team's top level (one search field per stack).
private struct SearchAtTop: ViewModifier {
    let isTop: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isTop { content.searchable(text: $text, prompt: Text("Search")) } else { content }
    }
}

/// A folder in a grid: compact, one line.
struct FolderRow: View {
    let name: String
    var isFavorite = false

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "folder.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.Palette.textSecondary)
            Text(verbatim: name)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Palette.accent)
                    .accessibilityLabel(Text("Favourite"))
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.Palette.textTertiary)
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(minHeight: Theme.Size.benchTouch)
        .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// A playlist in a grid, the same size as a video tile.
struct PlaylistTile: View {
    let title: String
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ZStack {
                Theme.Palette.control
                Image(systemName: "list.and.film")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(verbatim: title)
                    .font(Theme.Font.label)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Text(String(localized: "Playlist") + " · " + String(localized: "\(count) clips"))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

/// A team playlist: its videos in order, played one after another at a meeting.
struct SharedPlaylistView: View {
    let playlist: SharedPlaylist
    @Environment(\.modelContext) private var context
    @State private var store = TeamStore.shared
    @State private var presenting: [SharedVideo]?
    @State private var preparing = false

    var body: some View {
        let videos = store.videos(of: playlist, context: context)
        Group {
            if videos.isEmpty {
                EmptyLibrary(message: "The clips of this playlist are no longer in the team.") { EmptyView() }
            } else {
                List {
                    ForEach(Array(videos.enumerated()), id: \.element.key) { index, video in
                        HStack(spacing: Theme.Space.m) {
                            Text(verbatim: "\(index + 1)")
                                .font(Theme.Font.timecode)
                                .foregroundStyle(Theme.Palette.textSecondary)
                                .frame(width: 28)
                            Text(video.title).font(Theme.Font.body)
                            Spacer()
                            if let progress = store.downloads[video.key] {
                                ProgressView(value: progress).progressViewStyle(.circular).frame(width: 20)
                            } else {
                                Text(FrameMath.timecode(video.duration))
                                    .font(Theme.Font.timecodeSmall)
                                    .foregroundStyle(Theme.Palette.textSecondary)
                            }
                        }
                        .frame(minHeight: Theme.Size.touch)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle(playlist.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await store.saveToLibrary(playlist, context: context) } } label: {
                    Label("Save to my library", systemImage: "square.and.arrow.down")
                }
                Button { Task { await present(videos) } } label: {
                    if preparing { ProgressView() } else { Label("Present", systemImage: "play.rectangle") }
                }
                .disabled(videos.isEmpty || preparing)
            }
        }
        .fullScreenCover(isPresented: Binding(get: { presenting != nil }, set: { if !$0 { presenting = nil } })) {
            PresentationView(clips: presenting ?? [], startIndex: 0) { presenting = nil }
        }
    }

    /// Downloads what is missing, then plays them all.
    private func present(_ videos: [SharedVideo]) async {
        preparing = true
        defer { preparing = false }
        var ready: [SharedVideo] = []
        for video in videos where await store.download(video, context: context) { ready.append(video) }
        if !ready.isEmpty { presenting = ready }
    }
}

/// Choose a team and a folder in it (folders nest), for sharing or moving.
struct TeamFolderPicker: View {
    /// Moving stays in one team; sharing starts with the list of teams.
    var fixedTeam: TeamStore.Team?
    let actionTitle: LocalizedStringKey
    /// A folder that can't be chosen (and nothing inside it): the one being moved.
    var excluding: String?
    let onPick: (TeamStore.Team, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = TeamStore.shared

    private enum Route: Hashable {
        case team(String)
        case folder(teamID: String, recordName: String)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let fixedTeam {
                    level(team: fixedTeam, parent: nil)
                } else if store.teams.isEmpty {
                    EmptyLibrary(message: "Create a team in the sidebar first.") { EmptyView() }
                } else {
                    List(store.teams) { team in
                        NavigationLink(value: Route.team(team.id)) {
                            Label(team.name, systemImage: team.ref.isOwner ? "person.3" : "person.3.sequence")
                                .frame(minHeight: Theme.Size.touch)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .navigationTitle("Share to team")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .team(let id):
                    if let team = store.teams.first(where: { $0.id == id }) { level(team: team, parent: nil) }
                case .folder(let id, let name):
                    if let team = store.teams.first(where: { $0.id == id }) { level(team: team, parent: name) }
                }
            }
            .background(Theme.Palette.chrome)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func level(team: TeamStore.Team, parent: String?) -> some View {
        FolderLevel(team: team, parent: parent, actionTitle: actionTitle, excluding: excluding,
                    link: { Route.folder(teamID: team.id, recordName: $0) }) { folder in
            onPick(team, folder)
            dismiss()
        }
    }
}

/// One level of the folder picker.
private struct FolderLevel<Link: Hashable>: View {
    let team: TeamStore.Team
    /// Record name of the folder shown; nil for the team's top level.
    let parent: String?
    let actionTitle: LocalizedStringKey
    let excluding: String?
    let link: (String) -> Link
    let onPick: (String?) -> Void

    @Environment(\.modelContext) private var context
    @Query private var allFolders: [SharedFolder]
    @State private var naming: String?

    init(team: TeamStore.Team, parent: String?, actionTitle: LocalizedStringKey, excluding: String?,
         link: @escaping (String) -> Link, onPick: @escaping (String?) -> Void) {
        self.team = team
        self.parent = parent
        self.actionTitle = actionTitle
        self.excluding = excluding
        self.link = link
        self.onPick = onPick
        let teamID = team.id
        _allFolders = Query(filter: #Predicate<SharedFolder> { $0.teamID == teamID }, sort: \SharedFolder.name)
    }

    private var folders: [SharedFolder] {
        allFolders.filter { $0.parent == parent && $0.recordName != excluding }
    }

    private var title: String {
        parent.flatMap { name in allFolders.first { $0.recordName == name }?.name } ?? team.name
    }

    var body: some View {
        List {
            Section {
                ForEach(folders) { folder in
                    NavigationLink(value: link(folder.recordName)) {
                        Label(folder.name, systemImage: "folder")
                            .frame(minHeight: Theme.Size.touch)
                    }
                }
                Button { naming = "" } label: {
                    Label("New folder", systemImage: "folder.badge.plus")
                        .frame(minHeight: Theme.Size.touch)
                }
            } footer: {
                if folders.isEmpty {
                    Text("Choose the action above to put it here, or make a folder first.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.chrome)
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(actionTitle) { onPick(parent) }
            }
        }
        .alert("New folder", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: Binding(get: { naming ?? "" }, set: { naming = $0 }))
            Button("Cancel", role: .cancel) { naming = nil }
            Button("Create") {
                let name = (naming ?? "").trimmingCharacters(in: .whitespaces)
                naming = nil
                guard !name.isEmpty else { return }
                Task { _ = await TeamStore.shared.createFolder(named: name, in: parent, team: team, context: context) }
            }
        }
    }
}

/// "Share to team…" for anything in the library; the folder is chosen in a sheet.
struct ShareToTeamButton: View {
    let item: ShareItem
    @State private var store = TeamStore.shared

    var body: some View {
        if store.availability == .available {
            Button { store.pendingShare = item } label: {
                Label("Share to team…", systemImage: "person.2")
            }
        }
    }
}

/// Presents the system "invite people" sheet for a share.
enum CloudSharingPresenter {
    static func present(share: CKShare, container: CKContainer) {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        controller.modalPresentationStyle = .formSheet
        topViewController()?.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

/// New team: just a name. Coaches are invited from the team afterwards.
struct NewTeamSheet: View {
    let onCreated: (TeamStore.Team) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var creating = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Team name", text: $name)
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(Theme.Palette.recording)
                    } else {
                        Text("Videos in the team use the iCloud storage of whoever creates it.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Palette.chrome)
            .navigationTitle("New team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if creating {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await create() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func create() async {
        creating = true
        defer { creating = false }
        do {
            let team = try await TeamStore.shared.createTeam(named: name.trimmingCharacters(in: .whitespaces))
            onCreated(team)
            dismiss()
        } catch {
            self.error = TeamStore.message(for: error)
        }
    }
}

/// Upload progress, shown at the bottom of the library while sharing.
struct UploadBanner: View {
    @State private var store = TeamStore.shared

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            ForEach(store.uploads) { upload in
                HStack(spacing: Theme.Space.m) {
                    if upload.error != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.Palette.warning)
                    } else if upload.progress >= 1 {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Palette.accent)
                    } else {
                        ProgressView(value: upload.progress).progressViewStyle(.circular).frame(width: 20)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(upload.title).font(Theme.Font.label).lineLimit(1)
                        Text(upload.error ?? String(localized: "Sharing to \(upload.teamName)"))
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if upload.error != nil {
                        Button("Dismiss") { store.dismissUpload(upload.id) }.font(Theme.Font.label)
                    }
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: 480)
                .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            }
        }
        .padding(Theme.Space.l)
        .animation(.snappy(duration: 0.2), value: store.uploads.map(\.id))
    }
}
