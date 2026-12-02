import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: Matches

struct MatchGrid: View {
    @Binding var open: OpenItem?
    @Environment(\.modelContext) private var context
    @Query(sort: \Match.date, order: .reverse) private var matches: [Match]

    @State private var search = ""
    @State private var photoSelection: PhotosPickerItem?
    @State private var showsPhotoPicker = false
    @State private var showsFileImporter = false
    @State private var importing = false
    @State private var importError: String?
    @State private var renaming: Match?
    @State private var highlights: Match?
    @State private var highlightTypes: Set<String> = []
    @State private var stats: Match?
    @State private var newTitle = ""

    private var filtered: [Match] {
        guard !search.isEmpty else { return matches }
        return matches.filter { $0.title.localizedStandardContains(search) }
    }

    var body: some View {
        Group {
            if matches.isEmpty && !importing {
                EmptyLibrary(message: "Import a match video or record one live.") { importMenu }
            } else {
                VideoGrid(items: filtered) { match in
                    Button { open = .match(match) } label: {
                        VideoTile(
                            title: match.title,
                            thumbnailURL: match.thumbnailPath.map(MediaStore.url(for:)),
                            duration: match.duration,
                            subtitle: subtitle(for: match)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        ExportButton(item: match)
                        if !match.markers.isEmpty {
                            Button { stats = match } label: {
                                Label("Match statistics", systemImage: "chart.bar")
                            }
                            Button {
                                highlightTypes = []
                                highlights = match
                            } label: {
                                Label("Create highlights", systemImage: "film.stack")
                            }
                        }
                        ShareToTeamButton(item: .match(match))
                        Button {
                            newTitle = match.title
                            renaming = match
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button(role: .destructive) { delete(match) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Matches")
        .searchable(text: $search, prompt: Text("Search"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if importing { ProgressView() } else { importMenu }
            }
        }
        .photosPicker(isPresented: $showsPhotoPicker, selection: $photoSelection, matching: .videos,
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: photoSelection) { _, item in
            guard let item else { return }
            photoSelection = nil
            Task { await importFromPhotos(item) }
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                for url in urls { await importFile(url, securityScoped: true) }
            }
        }
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .sheet(item: $highlights) { match in
            HighlightsSheet(match: match, onDone: { clip in open = .clip(clip) }, initialTypes: highlightTypes)
        }
        .sheet(item: $stats) { match in
            MatchStatsSheet(match: match) { typeID in
                highlightTypes = [typeID]
                Task {
                    // Let the statistics sheet go away before the next one comes up.
                    try? await Task.sleep(for: .milliseconds(450))
                    highlights = match
                }
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                if let renaming, !title.isEmpty {
                    renaming.title = title
                    try? context.save()
                }
                renaming = nil
            }
        }
    }

    private func subtitle(for match: Match) -> String {
        let date = match.date.formatted(date: .abbreviated, time: .omitted)
        let clips = match.clips.count
        return clips == 0 ? date : "\(date) · " + String(localized: "\(clips) clips")
    }

    private var importMenu: some View {
        Menu {
            // A PhotosPicker inside a Menu disappears with the menu and never shows; present it from here.
            Button { showsPhotoPicker = true } label: {
                Label("From Photos", systemImage: "photo.on.rectangle")
            }
            Button { showsFileImporter = true } label: {
                Label("From Files", systemImage: "folder")
            }
        } label: {
            Label("Import", systemImage: "plus")
        }
    }

    private func importFromPhotos(_ item: PhotosPickerItem) async {
        importing = true
        defer { importing = false }
        do {
            guard let movie = try await item.loadTransferable(type: MovieFile.self) else { return }
            await importFile(movie.url, securityScoped: false)
            try? FileManager.default.removeItem(at: movie.url)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func importFile(_ url: URL, securityScoped: Bool) async {
        importing = true
        defer { importing = false }
        let scoped = securityScoped && url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let path = try MediaStore.importVideo(from: url)
            let stored = MediaStore.url(for: path)
            let duration = await MediaStore.duration(of: stored)
            let match = Match(title: url.deletingPathExtension().lastPathComponent, videoPath: path,
                              duration: duration, source: .imported)
            match.thumbnailPath = await MediaStore.makeThumbnail(for: stored, at: min(1, duration / 2))
            context.insert(match)
            try context.save()
        } catch {
            importError = error.localizedDescription
        }
    }

    private func delete(_ match: Match) {
        for clip in match.clips {
            MediaStore.remove(clip.videoPath)
            MediaStore.remove(clip.thumbnailPath)
        }
        MediaStore.remove(match.videoPath)
        MediaStore.remove(match.thumbnailPath)
        context.delete(match)
        try? context.save()
    }
}

/// A movie from the photo library, copied to a temporary file.
struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let destination = FileManager.default.temporaryDirectory
                .appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return MovieFile(url: destination)
        }
    }
}

// MARK: Clips

/// Clips grouped into folders: one per match (named after it, renamed with it),
/// plus one for clips without a match (tactics boards). Searching lists clips directly.
struct ClipGrid: View {
    @Binding var open: OpenItem?
    @Environment(\.modelContext) private var context
    @Query(sort: \Clip.createdAt, order: .reverse) private var clips: [Clip]
    @State private var search = ""
    @State private var renaming: Match?
    @State private var newTitle = ""
    @State private var opensFirstFolder = false

    private var folders: [ClipFolder] {
        var byMatch: [PersistentIdentifier: [Clip]] = [:]
        var loose: [Clip] = []
        for clip in clips {
            if let match = clip.match { byMatch[match.persistentModelID, default: []].append(clip) } else { loose.append(clip) }
        }
        var result = byMatch.values.compactMap { clips in clips.first?.match.map { ClipFolder(match: $0, clips: clips) } }
        if !loose.isEmpty { result.append(ClipFolder(match: nil, clips: loose)) }
        // Newest activity first.
        return result.sorted { $0.latest > $1.latest }
    }

    private var found: [Clip] {
        clips.filter {
            $0.title.localizedStandardContains(search) || ($0.match?.title.localizedStandardContains(search) ?? false)
        }
    }

    var body: some View {
        Group {
            if clips.isEmpty {
                EmptyLibrary(message: "Clips you make during a match appear here.") { EmptyView() }
            } else if !search.isEmpty {
                VideoGrid(items: found) { ClipTile(clip: $0, open: $open) }
            } else {
                VideoGrid(items: folders) { folder in
                    NavigationLink {
                        ClipFolderView(folder: folder, open: $open)
                    } label: {
                        VideoTile(
                            title: folder.title,
                            thumbnailURL: folder.thumbnailPath.map(MediaStore.url(for:)),
                            duration: folder.clips.reduce(0) { $0 + $1.duration },
                            subtitle: folder.subtitle,
                            isFolder: true
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if let match = folder.match {
                            Button {
                                newTitle = match.title
                                renaming = match
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            Button { open = .match(match) } label: {
                                Label("Open match", systemImage: "film")
                            }
                        }
                        ShareToTeamButton(item: .clips(title: folder.title, folder.clips))
                    }
                }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Clips")
        .searchable(text: $search, prompt: Text("Search"))
        .navigationDestination(isPresented: $opensFirstFolder) {
            if let folder = folders.first { ClipFolderView(folder: folder, open: $open) }
        }
        #if DEBUG
        // `-openClipFolder YES` (with `-showClips`): opens the newest folder (promo).
        .task {
            guard UserDefaults.standard.bool(forKey: "openClipFolder") else { return }
            try? await Task.sleep(for: .milliseconds(1200))
            opensFirstFolder = true
        }
        #endif
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                if let renaming, !title.isEmpty {
                    renaming.title = title
                    try? context.save()
                }
                renaming = nil
            }
        } message: {
            Text("The match is renamed too.")
        }
    }
}

/// The clips of one match, or of none.
struct ClipFolder: Identifiable {
    let match: Match?
    let clips: [Clip]

    var id: String { match?.id.uuidString ?? "none" }
    var latest: Date { clips.map(\.createdAt).max() ?? .distantPast }
    var title: String { match?.title ?? String(localized: "Without a match") }
    var thumbnailPath: String? {
        clips.first(where: { $0.thumbnailPath != nil })?.thumbnailPath ?? match?.thumbnailPath
    }
    var subtitle: String {
        let date = (match?.date ?? latest).formatted(date: .abbreviated, time: .omitted)
        return String(localized: "\(clips.count) clips") + " · " + date
    }
}

struct ClipFolderView: View {
    let folder: ClipFolder
    @Binding var open: OpenItem?
    @Query(sort: \Clip.createdAt, order: .reverse) private var allClips: [Clip]

    /// Filtered in code: optional comparisons in a predicate misbehave on iOS 17.
    private var clips: [Clip] {
        let id = folder.match?.id
        return allClips.filter { $0.match?.id == id }
    }

    var body: some View {
        Group {
            if clips.isEmpty {
                EmptyLibrary(message: "No clips left in this folder.") { EmptyView() }
            } else {
                VideoGrid(items: clips) { ClipTile(clip: $0, open: $open, showsMatch: false) }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle(folder.match?.title ?? folder.title)
        .toolbar {
            if let match = folder.match {
                ToolbarItem(placement: .primaryAction) {
                    Button { open = .match(match) } label: {
                        Label("Open match", systemImage: "film")
                    }
                }
            }
        }
    }
}

/// A clip in the library, with its actions.
struct ClipTile: View {
    let clip: Clip
    @Binding var open: OpenItem?
    var showsMatch = true
    @Environment(\.modelContext) private var context

    var body: some View {
        Button { open = .clip(clip) } label: {
            VideoTile(
                title: clip.title,
                thumbnailURL: (clip.thumbnailPath ?? clip.match?.thumbnailPath).map(MediaStore.url(for:)),
                duration: clip.duration,
                subtitle: subtitle
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            ExportButton(item: clip)
            AddToPlaylistMenu(clip: clip)
            ShareToTeamButton(item: .clip(clip))
            Button(role: .destructive) {
                MediaStore.remove(clip.videoPath)
                MediaStore.remove(clip.thumbnailPath)
                context.delete(clip)
                try? context.save()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private var subtitle: String {
        let date = clip.createdAt.formatted(date: .abbreviated, time: .omitted)
        let source = showsMatch ? (clip.match?.title ?? date) : date
        switch clip.kind {
        case .clip: return source
        case .analysis: return String(localized: "Recorded analysis") + " · " + source
        case .reel: return String(localized: "Highlights") + " · " + source
        }
    }
}

// MARK: Shared pieces

/// Lazy adaptive grid: only visible tiles exist, so it scales to large libraries.
struct VideoGrid<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    @ViewBuilder let tile: (Item) -> Tile

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 360), spacing: Theme.Space.l)],
                      alignment: .leading, spacing: Theme.Space.xl) {
                ForEach(items) { tile($0) }
            }
            .padding(Theme.Space.xl)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

struct VideoTile: View {
    let title: String
    let thumbnailURL: URL?
    let duration: Double
    let subtitle: String
    /// Set while the video is being downloaded.
    var progress: Double?
    /// A folder of clips: total length and a folder badge.
    var isFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ThumbnailImage(url: thumbnailURL)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if progress != nil {
                        ZStack {
                            Color.black.opacity(0.55)
                            ProgressView().tint(.white)
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if isFolder {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                            .padding(Theme.Space.s)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(FrameMath.timecode(duration))
                        .font(Theme.Font.timecodeSmall)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                        .padding(Theme.Space.s)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(title)
                    .font(Theme.Font.label)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

struct EmptyLibrary<Action: View>: View {
    let message: LocalizedStringKey
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            Text(message)
                .font(Theme.Font.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
            action()
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
