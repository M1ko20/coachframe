import SwiftData
import SwiftUI

/// Clips in the order a coach wants to show them at a team meeting.
@Model
final class Playlist {
    var id: UUID = UUID()
    var title: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// `Clip.id`s in order, as JSON.
    var clipIDsData: Data?

    init(title: String) {
        self.title = title
    }

    var clipIDs: [UUID] {
        get { clipIDsData.flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? [] }
        set {
            clipIDsData = try? JSONEncoder().encode(newValue)
            updatedAt = .now
        }
    }

    /// The clips that still exist, in order.
    func clips(from all: [Clip]) -> [Clip] {
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return clipIDs.compactMap { byID[$0] }
    }

    func add(_ clips: [Clip]) {
        var ids = clipIDs
        for clip in clips where !ids.contains(clip.id) { ids.append(clip.id) }
        clipIDs = ids
    }
}

// MARK: Library

struct PlaylistList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Playlist.updatedAt, order: .reverse) private var playlists: [Playlist]
    @Query private var clips: [Clip]
    @State private var renaming: Playlist?
    @State private var newTitle = ""

    var body: some View {
        Group {
            if playlists.isEmpty {
                EmptyLibrary(message: "Line up clips for a team meeting and play them one after another.") {
                    Button("New playlist") { create() }
                }
            } else {
                List {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: playlist.id) {
                            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                Text(playlist.title)
                                    .font(Theme.Font.body)
                                    .foregroundStyle(Theme.Palette.textPrimary)
                                let items = playlist.clips(from: clips)
                                Text(verbatim: String(localized: "\(items.count) clips") + " · "
                                     + FrameMath.timecode(items.reduce(0) { $0 + $1.duration }))
                                    .font(Theme.Font.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.Palette.textSecondary)
                            }
                            .padding(.vertical, Theme.Space.xs)
                        }
                        .contextMenu {
                            Button {
                                newTitle = playlist.title
                                renaming = playlist
                            } label: { Label("Rename", systemImage: "pencil") }
                            ShareToTeamButton(item: .playlist(playlist))
                            Button(role: .destructive) {
                                context.delete(playlist)
                                try? context.save()
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { context.delete(playlists[index]) }
                        try? context.save()
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Playlists")
        .navigationDestination(for: UUID.self) { id in
            if let playlist = playlists.first(where: { $0.id == id }) {
                PlaylistDetail(playlist: playlist)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { create() } label: { Label("New playlist", systemImage: "plus") }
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

    private func create() {
        let playlist = Playlist(title: String(localized: "Meeting \(Date.now.formatted(date: .abbreviated, time: .omitted))"))
        context.insert(playlist)
        try? context.save()
    }
}

/// The clips of one playlist: reorder, remove, add, present.
struct PlaylistDetail: View {
    let playlist: Playlist

    @Environment(\.modelContext) private var context
    @Query(sort: \Clip.createdAt, order: .reverse) private var allClips: [Clip]
    @State private var picking = false
    @State private var presenting: Int?

    private var clips: [Clip] { playlist.clips(from: allClips) }

    var body: some View {
        Group {
            if clips.isEmpty {
                EmptyLibrary(message: "Add clips, analyses or highlights to show them at the meeting.") {
                    Button("Add clips") { picking = true }
                }
            } else {
                List {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                        Button { presenting = index } label: { row(clip, number: index + 1) }
                            .buttonStyle(.plain)
                    }
                    .onMove { source, destination in
                        var ids = clips.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        playlist.clipIDs = ids
                        try? context.save()
                    }
                    .onDelete { offsets in
                        var ids = clips.map(\.id)
                        ids.remove(atOffsets: offsets)
                        playlist.clipIDs = ids
                        try? context.save()
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle(playlist.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { picking = true } label: { Label("Add clips", systemImage: "plus") }
                Button { presenting = 0 } label: { Label("Present", systemImage: "play.rectangle") }
                    .disabled(clips.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .sheet(isPresented: $picking) {
            ClipPicker(excluded: Set(playlist.clipIDs)) { picked in
                playlist.add(picked)
                try? context.save()
            }
        }
        .fullScreenCover(item: Binding(get: { presenting.map(PresentationStart.init) }, set: { presenting = $0?.index })) { start in
            PresentationView(clips: clips, startIndex: start.index) { presenting = nil }
        }
    }

    private func row(_ clip: Clip, number: Int) -> some View {
        HStack(spacing: Theme.Space.m) {
            Text(verbatim: "\(number)")
                .font(Theme.Font.timecode)
                .foregroundStyle(Theme.Palette.textSecondary)
                .frame(width: 28, alignment: .trailing)
            ThumbnailImage(url: (clip.thumbnailPath ?? clip.match?.thumbnailPath).map(MediaStore.url(for:)), maxPixelSize: 240)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(width: 96)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(clip.title)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                if let match = clip.match {
                    Text(match.title)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Text(FrameMath.timecode(clip.duration))
                .font(Theme.Font.timecodeSmall)
                .foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(.vertical, Theme.Space.xxs)
        .contentShape(Rectangle())
    }
}

private struct PresentationStart: Identifiable {
    let index: Int
    var id: Int { index }
}

/// Pick clips to add to a playlist.
struct ClipPicker: View {
    let excluded: Set<UUID>
    let onAdd: ([Clip]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Clip.createdAt, order: .reverse) private var clips: [Clip]
    @State private var selected: Set<UUID> = []

    private var available: [Clip] { clips.filter { !excluded.contains($0.id) } }

    var body: some View {
        NavigationStack {
            Group {
                if available.isEmpty {
                    EmptyLibrary(message: "No more clips to add. Make clips during a match or from a video.") { EmptyView() }
                } else {
                    List(available, selection: $selected) { clip in
                        HStack(spacing: Theme.Space.m) {
                            ThumbnailImage(url: (clip.thumbnailPath ?? clip.match?.thumbnailPath).map(MediaStore.url(for:)),
                                           maxPixelSize: 240)
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .frame(width: 80)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                Text(clip.title).font(Theme.Font.body).lineLimit(1)
                                Text(verbatim: (clip.match?.title ?? "") + " · " + FrameMath.timecode(clip.duration))
                                    .font(Theme.Font.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.Palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .tag(clip.id)
                    }
                    .environment(\.editMode, .constant(.active))
                }
            }
            .navigationTitle("Add clips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        // Oldest first: the order they happened in.
                        onAdd(available.filter { selected.contains($0.id) }.reversed())
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// "Add to playlist" submenu for a clip.
struct AddToPlaylistMenu: View {
    let clip: Clip

    @Environment(\.modelContext) private var context
    @Query(sort: \Playlist.updatedAt, order: .reverse) private var playlists: [Playlist]

    var body: some View {
        Menu {
            ForEach(playlists) { playlist in
                Button(playlist.title) {
                    playlist.add([clip])
                    try? context.save()
                }
            }
            Button {
                let playlist = Playlist(title: String(localized: "Meeting \(Date.now.formatted(date: .abbreviated, time: .omitted))"))
                playlist.add([clip])
                context.insert(playlist)
                try? context.save()
            } label: {
                Label("New playlist", systemImage: "plus")
            }
        } label: {
            Label("Add to playlist", systemImage: "list.and.film")
        }
    }
}
