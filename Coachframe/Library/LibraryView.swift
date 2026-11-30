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
                        ShareToTeamMenu(item: match)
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
            PhotosPicker(selection: $photoSelection, matching: .videos, photoLibrary: .shared()) {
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

struct ClipGrid: View {
    @Binding var open: OpenItem?
    @Environment(\.modelContext) private var context
    @Query(sort: \Clip.createdAt, order: .reverse) private var clips: [Clip]
    @State private var search = ""

    private var filtered: [Clip] {
        guard !search.isEmpty else { return clips }
        return clips.filter {
            $0.title.localizedStandardContains(search) || ($0.match?.title.localizedStandardContains(search) ?? false)
        }
    }

    var body: some View {
        Group {
            if clips.isEmpty {
                EmptyLibrary(message: "Clips you make during a match appear here.") { EmptyView() }
            } else {
                VideoGrid(items: filtered) { clip in
                    Button { open = .clip(clip) } label: {
                        VideoTile(
                            title: clip.title,
                            thumbnailURL: (clip.thumbnailPath ?? clip.match?.thumbnailPath).map(MediaStore.url(for:)),
                            duration: clip.duration,
                            subtitle: subtitle(for: clip)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        ExportButton(item: clip)
                        AddToPlaylistMenu(clip: clip)
                        ShareToTeamMenu(item: clip)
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
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Clips")
        .searchable(text: $search, prompt: Text("Search"))
    }

    private func subtitle(for clip: Clip) -> String {
        let source = clip.match?.title ?? clip.createdAt.formatted(date: .abbreviated, time: .omitted)
        switch clip.kind {
        case .clip: return source
        case .analysis: return String(localized: "Recorded analysis") + " · " + source
        case .reel: return String(localized: "Highlights") + " · " + source
        }
    }
}

// MARK: Shared pieces

/// "Share to team" submenu for a match or clip.
struct ShareToTeamMenu: View {
    let item: any Analyzable
    @State private var store = TeamStore.shared

    var body: some View {
        if store.availability == .available {
            Menu {
                if store.teams.isEmpty {
                    Text("Create a team first")
                }
                ForEach(store.teams) { team in
                    Button(team.name) {
                        if let source = TeamStore.UploadSource(item) { store.upload(source, to: team) }
                    }
                }
            } label: {
                Label("Share to team", systemImage: "person.2")
            }
        }
    }
}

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
