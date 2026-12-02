import SwiftData
import SwiftUI

enum SidebarItem: Hashable {
    case matches
    case clips
    case boards
    case playlists
    case team(String)
    /// A starred team folder: team id and the folder's record name.
    case teamFolder(String, String)
}

/// What the analysis workspace has open.
enum OpenItem: Identifiable {
    case match(Match)
    case clip(Clip)
    case shared(SharedVideo)

    var id: PersistentIdentifier {
        switch self {
        case .match(let match): match.persistentModelID
        case .clip(let clip): clip.persistentModelID
        case .shared(let video): video.persistentModelID
        }
    }

    var analyzable: any Analyzable {
        switch self {
        case .match(let match): match
        case .clip(let clip): clip
        case .shared(let video): video
        }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    /// On a phone the app is mostly the camera for an iPad, so it opens on the sidebar with that button.
    @State private var selection: SidebarItem? = UIDevice.current.userInterfaceIdiom == .phone ? nil : .matches
    @State private var open: OpenItem?
    @State private var openBoard: Board?
    @State private var showsLiveSetup = false
    @State private var showsCameraMode = false
    @State private var debugPresentation: [Clip]?
    @State private var showsNewTeam = false
    @State private var live: LiveSession?
    @State private var teams = TeamStore.shared
    @State private var favorites = FolderFavorites.shared
    @Query(sort: \SharedFolder.name) private var sharedFolders: [SharedFolder]

    private var favoriteFolders: [SharedFolder] {
        sharedFolders.filter { folder in
            favorites.contains(folder) && teams.teams.contains { $0.id == folder.teamID }
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            NavigationStack {
                detail
                    .navigationDestination(for: TeamRoute.self) { route in teamDestination(route) }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    ExportBanner()
                    UploadBanner()
                }
            }
        }
        .fullScreenCover(item: $open) { item in
            AnalysisWorkspace(item: item.analyzable) { open = nil }
        }
        .fullScreenCover(item: $openBoard) { board in
            BoardEditor(board: board) { openBoard = nil }
        }
        .sheet(isPresented: $showsLiveSetup) {
            LiveSetupView { source, title in
                showsLiveSetup = false
                live = LiveSession(source: source, title: title, context: context)
            } onCancel: {
                showsLiveSetup = false
            }
        }
        .sheet(isPresented: $showsNewTeam) {
            NewTeamSheet { team in selection = .team(team.id) }
        }
        .fullScreenCover(isPresented: $showsCameraMode) {
            CameraModeView { showsCameraMode = false }
        }
        .fullScreenCover(item: $live) { session in
            LiveView(session: session) { live = nil }
        }
        .sheet(item: $teams.pendingShare) { item in
            TeamFolderPicker(actionTitle: "Share here") { team, folder in
                Task { await teams.share(item, to: team, folder: folder, context: context) }
            }
        }
        .alert("iCloud", isPresented: Binding(get: { teams.lastError != nil }, set: { if !$0 { teams.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(teams.lastError ?? "")
        }
        .task {
            // Before the debug seed, which may start a new live session.
            await LiveRecovery.repair(context: context)
            // One-step sketches left over when the app ended with a board open.
            for board in ((try? context.fetch(FetchDescriptor<Board>())) ?? []) where board.isDraft && board.steps.count < 2 {
                context.delete(board)
            }
            try? context.save()
            await teams.refresh()
        }
        #if DEBUG
        .onAppear { DebugSeed.applyOrientation() }
        .task { await DebugSeed.run(context: context, open: { open = $0 }, openBoard: { openBoard = $0 },
                                     openCameraMode: { showsCameraMode = true }, startLive: { live = $0 },
                                     select: { selection = $0 }, present: { debugPresentation = $0 }) }
        .fullScreenCover(isPresented: Binding(get: { debugPresentation != nil }, set: { if !$0 { debugPresentation = nil } })) {
            PresentationView(clips: debugPresentation ?? [], startIndex: 0) { debugPresentation = nil }
        }
        #endif
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Library") {
                Label("Matches", systemImage: "film.stack").tag(SidebarItem.matches)
                Label("Clips", systemImage: "scissors").tag(SidebarItem.clips)
                Label("Tactics boards", systemImage: "sportscourt").tag(SidebarItem.boards)
                Label("Playlists", systemImage: "list.and.film").tag(SidebarItem.playlists)
            }
            if !favoriteFolders.isEmpty {
                Section("Favourites") {
                    ForEach(favoriteFolders) { folder in
                        Label(folder.name, systemImage: "star")
                            .tag(SidebarItem.teamFolder(folder.teamID, folder.recordName))
                    }
                }
            }
            Section("Teams") {
                switch teams.availability {
                case .available, .unknown:
                    ForEach(teams.teams) { team in
                        Label(team.name, systemImage: team.ref.isOwner ? "person.3" : "person.3.sequence")
                            .tag(SidebarItem.team(team.id))
                    }
                    Button { showsNewTeam = true } label: {
                        Label("New team", systemImage: "plus")
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                case .noAccount:
                    Text("Sign in to iCloud in Settings to share videos with other coaches.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                case .restricted, .unavailable:
                    Text("iCloud is not available right now.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
            }
        }
        .font(Theme.Font.body)
        .navigationTitle("Coachframe")
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.chrome)
        .refreshable { await teams.refresh() }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Theme.Space.s) {
            Button { showsCameraMode = true } label: {
                HStack(spacing: Theme.Space.s) {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Text("Use as camera").font(Theme.Font.label)
                    Spacer()
                }
                .padding(.horizontal, Theme.Space.l)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.touch)
                .foregroundStyle(Theme.Palette.textPrimary)
            }
            .buttonStyle(.plain)
            Button { showsLiveSetup = true } label: {
                HStack(spacing: Theme.Space.s) {
                    Circle().fill(Theme.Palette.recording).frame(width: 10, height: 10)
                    Text("Record a match").font(Theme.Font.label)
                    Spacer()
                }
                .padding(.horizontal, Theme.Space.l)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.benchTouch)
                .foregroundStyle(Theme.Palette.textPrimary)
                .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            }
            .buttonStyle(.plain)
            }
            .padding(Theme.Space.l)
        }
    }

    @ViewBuilder
    private func teamDestination(_ route: TeamRoute) -> some View {
        switch route {
        case .folder(let teamID, let name):
            if let team = teams.teams.first(where: { $0.id == teamID }),
               let folder = sharedFolders.first(where: { $0.teamID == teamID && $0.recordName == name }) {
                TeamView(team: team, folder: folder, open: $open, openBoard: $openBoard)
            } else {
                EmptyLibrary(message: "This folder is no longer available.") { EmptyView() }
            }
        case .playlist(let key):
            if let playlist = try? context.fetch(FetchDescriptor<SharedPlaylist>(predicate: #Predicate { $0.key == key })).first {
                SharedPlaylistView(playlist: playlist)
            } else {
                EmptyLibrary(message: "The clips of this playlist are no longer in the team.") { EmptyView() }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .matches {
        case .matches:
            MatchGrid(open: $open)
        case .clips:
            ClipGrid(open: $open)
        case .boards:
            BoardGrid(open: $openBoard)
        case .playlists:
            PlaylistList()
        case .team(let id):
            if let team = teams.teams.first(where: { $0.id == id }) {
                TeamView(team: team, open: $open, openBoard: $openBoard).id(team.id)
            } else {
                EmptyLibrary(message: "This team is no longer available.") { EmptyView() }
            }
        case .teamFolder(let teamID, let name):
            if let team = teams.teams.first(where: { $0.id == teamID }),
               let folder = sharedFolders.first(where: { $0.teamID == teamID && $0.recordName == name }) {
                TeamView(team: team, folder: folder, open: $open, openBoard: $openBoard).id(folder.key)
            } else {
                EmptyLibrary(message: "This folder is no longer available.") { EmptyView() }
            }
        }
    }
}
