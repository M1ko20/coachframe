import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum LibrarySection: String, Hashable, CaseIterable {
    case matches, clips

    var title: LocalizedStringKey {
        switch self {
        case .matches: "Matches"
        case .clips: "Clips"
        }
    }

    var systemImage: String {
        switch self {
        case .matches: "film.stack"
        case .clips: "scissors"
        }
    }
}

/// What the workspace has open.
enum OpenItem: Identifiable {
    case match(Match)
    case clip(Clip)

    var id: PersistentIdentifier {
        switch self {
        case .match(let match): match.persistentModelID
        case .clip(let clip): clip.persistentModelID
        }
    }

    var analyzable: any Analyzable {
        switch self {
        case .match(let match): match
        case .clip(let clip): clip
        }
    }
}

struct RootView: View {
    @State private var section: LibrarySection? = .matches
    @State private var open: OpenItem?
    @State private var showsLiveSetup = false
    @State private var live: LiveSession?

    var body: some View {
        NavigationSplitView {
            List(LibrarySection.allCases, id: \.self, selection: $section) { item in
                Label(item.title, systemImage: item.systemImage)
                    .font(Theme.Font.body)
            }
            .navigationTitle("Playmaker")
            .scrollContentBackground(.hidden)
            .background(Theme.Palette.chrome)
            .safeAreaInset(edge: .bottom) {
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
                .padding(Theme.Space.l)
            }
        } detail: {
            NavigationStack {
                switch section ?? .matches {
                case .matches: MatchGrid(open: $open)
                case .clips: ClipGrid(open: $open)
                }
            }
        }
        .fullScreenCover(item: $open) { item in
            AnalysisWorkspace(item: item.analyzable) { open = nil }
        }
        .sheet(isPresented: $showsLiveSetup) {
            LiveSetupView { source, title in
                showsLiveSetup = false
                live = LiveSession(source: source, title: title, context: context)
            } onCancel: {
                showsLiveSetup = false
            }
        }
        .fullScreenCover(item: $live) { session in
            LiveView(session: session) { live = nil }
        }
        #if DEBUG
        .task {
            await DebugSeed.run(context: context) { open = $0 }
            if UserDefaults.standard.bool(forKey: "startLive"), let path = UserDefaults.standard.string(forKey: "seedVideo") {
                live = LiveSession(source: FileVideoSource(url: URL(filePath: path)), title: "Debug live", context: context)
            }
        }
        #endif
    }

    @Environment(\.modelContext) private var context
}

#if DEBUG
/// Development helpers driven by launch arguments (simulator screenshots, UI checks):
/// `-seedVideo <path>` imports a video once, `-openFirst YES` opens the newest match,
/// `-startLive YES` starts the live mode with the seed video as the camera.
enum DebugSeed {
    static func run(context: ModelContext, open: (OpenItem) -> Void) async {
        let defaults = UserDefaults.standard
        if let path = defaults.string(forKey: "seedVideo"),
           (try? context.fetchCount(FetchDescriptor<Match>())) == 0 {
            let source = URL(filePath: path)
            if let relative = try? MediaStore.importVideo(from: source) {
                let stored = MediaStore.url(for: relative)
                let duration = await MediaStore.duration(of: stored)
                let match = Match(title: "Sample match", videoPath: relative, duration: duration, source: .imported)
                match.thumbnailPath = await MediaStore.makeThumbnail(for: stored)
                context.insert(match)
                try? context.save()
            }
        }
        if defaults.bool(forKey: "openFirst") {
            var descriptor = FetchDescriptor<Match>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 1
            if let match = try? context.fetch(descriptor).first { open(.match(match)) }
        }
    }
}
#endif

// MARK: Matches

struct MatchGrid: View {
    @Binding var open: OpenItem?
    @Environment(\.modelContext) private var context
    @Query(sort: \Match.date, order: .reverse) private var matches: [Match]

    @State private var photoSelection: PhotosPickerItem?
    @State private var showsFileImporter = false
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        Group {
            if matches.isEmpty && !importing {
                EmptyLibrary(message: "Import a match video to start.") { importMenu }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 360), spacing: Theme.Space.l)],
                              spacing: Theme.Space.xl) {
                        ForEach(matches) { match in
                            Button { open = .match(match) } label: {
                                VideoTile(title: match.title, thumbnailPath: match.thumbnailPath,
                                          duration: match.duration, date: match.date)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) { delete(match) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(Theme.Space.xl)
                }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Matches")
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
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]) { result in
            if case .success(let url) = result { Task { await importFile(url, securityScoped: true) } }
        }
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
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
    @Query(sort: \Clip.createdAt, order: .reverse) private var clips: [Clip]

    var body: some View {
        Group {
            if clips.isEmpty {
                EmptyLibrary(message: "Clips you make during a match appear here.") { EmptyView() }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 360), spacing: Theme.Space.l)],
                              spacing: Theme.Space.xl) {
                        ForEach(clips) { clip in
                            Button { open = .clip(clip) } label: {
                                VideoTile(title: clip.title, thumbnailPath: clip.thumbnailPath ?? clip.match?.thumbnailPath,
                                          duration: clip.duration, date: clip.createdAt)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(Theme.Space.xl)
                }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Clips")
    }
}

// MARK: Shared pieces

struct VideoTile: View {
    let title: String
    let thumbnailPath: String?
    let duration: Double
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Color.black
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let thumbnailPath, let image = UIImage(contentsOfFile: MediaStore.url(for: thumbnailPath).path) {
                        Image(uiImage: image).resizable().scaledToFill()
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
                Text(date, format: .dateTime.day().month().year())
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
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
            action()
                .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
