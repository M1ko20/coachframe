import SwiftData
import SwiftUI
import UIKit

/// A tactics board: drawings on an empty rink.
@Model
final class Board {
    var id: UUID = UUID()
    var title: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// The first step's drawings (previews, export, older versions).
    var annotationsData: Data?
    /// All steps of an animated board, `[[Annotation]]` as JSON; nil with one step.
    var stepsData: Data?
    var layoutRaw: String = RinkLayout.full.rawValue
    /// How fast the steps play (1 = normal).
    var playbackSpeed: Double = 1.0
    /// A new board still being sketched: with one step it is discarded on close;
    /// once it has two steps it is kept like any other.
    var isDraft: Bool = false
    /// Set for a board shared in a team (`TeamRef.id`); such boards are not in the own library.
    var teamID: String?
    /// The board's record in the team zone.
    var teamRecordName: String?
    /// Record name of the team folder it is in; nil at the top.
    var teamFolder: String?
    /// `updatedAt` as last read from or written to iCloud. Later edits are not uploaded yet.
    var teamSyncedAt: Date?

    var hasUnsyncedTeamEdits: Bool {
        guard teamID != nil, let teamSyncedAt else { return false }
        return updatedAt.timeIntervalSince(teamSyncedAt) > 0.5
    }

    init(title: String) {
        self.title = title
    }

    var layout: RinkLayout {
        get { RinkLayout(rawValue: layoutRaw) ?? .full }
        set { layoutRaw = newValue.rawValue }
    }

    /// The positions of a play, one drawing per step. Always at least one.
    var steps: [[Annotation]] {
        get {
            if let stepsData, let steps = try? JSONDecoder().decode([[Annotation]].self, from: stepsData), !steps.isEmpty {
                return steps
            }
            return [AnnotationCoding.decode(annotationsData)]
        }
        set {
            let steps = newValue.isEmpty ? [[]] : newValue
            stepsData = steps.count > 1 ? try? JSONEncoder().encode(steps) : nil
            annotationsData = AnnotationCoding.encode(steps[0])
        }
    }
}

// MARK: Library

struct BoardGrid: View {
    @Binding var open: Board?
    @Environment(\.modelContext) private var context
    @Query(sort: \Board.updatedAt, order: .reverse) private var allBoards: [Board]
    /// Own boards only (team boards live in the team). Filtered in code for iOS 17.
    private var boards: [Board] { allBoards.filter { $0.teamID == nil } }
    @State private var renaming: Board?
    @State private var newTitle = ""

    var body: some View {
        Group {
            if boards.isEmpty {
                EmptyLibrary(message: "Draw plays on an empty rink and explain them with your voice.") {
                    Button("New board") { create() }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 360), spacing: Theme.Space.l)],
                              alignment: .leading, spacing: Theme.Space.xl) {
                        ForEach(boards) { board in
                            Button { open = board } label: { BoardTile(board: board) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button { BoardExport.shareImage(of: board) } label: {
                                        Label("Export image", systemImage: "square.and.arrow.up")
                                    }
                                    Button {
                                        newTitle = board.title
                                        renaming = board
                                    } label: { Label("Rename", systemImage: "pencil") }
                                    Button { duplicate(board) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                                    ShareToTeamButton(item: .board(board))
                                    Button(role: .destructive) {
                                        context.delete(board)
                                        try? context.save()
                                    } label: { Label("Delete", systemImage: "trash") }
                                }
                        }
                    }
                    .padding(Theme.Space.xl)
                }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle("Tactics boards")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { create() } label: { Label("New board", systemImage: "plus") }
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
        let board = Board(title: String(localized: "Board \(boards.count + 1)"))
        board.isDraft = true
        context.insert(board)
        try? context.save()
        open = board
    }

    private func duplicate(_ board: Board) {
        let copy = Board(title: String(localized: "\(board.title) (copy)"))
        copy.annotationsData = board.annotationsData
        copy.stepsData = board.stepsData
        copy.layoutRaw = board.layoutRaw
        copy.playbackSpeed = board.playbackSpeed
        context.insert(copy)
        try? context.save()
    }
}

/// A board in a grid: the first step on the rink, its name and last change.
struct BoardTile: View {
    let board: Board

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            BoardPreview(annotations: AnnotationCoding.decode(board.annotationsData), layout: board.layout)
                .aspectRatio(RinkRenderer.size.width / RinkRenderer.size.height, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) {
                    if board.stepsData != nil {
                        Label { Text(verbatim: "\(board.steps.count)") } icon: { Image(systemName: "play.square.stack") }
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .padding(.horizontal, Theme.Space.s)
                            .padding(.vertical, Theme.Space.xs)
                            .background(Theme.Palette.chrome.opacity(0.85), in: Capsule())
                            .padding(Theme.Space.s)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(board.title)
                    .font(Theme.Font.label)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Text(board.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .contentShape(Rectangle())
    }
}

/// The rink with drawings, fitted into the view (the rest in the surround colour).
struct BoardPreview: View {
    let annotations: [Annotation]
    var layout: RinkLayout = .full

    var body: some View {
        Canvas { context, size in
            context.withCGContext { ctx in
                let rect = VideoFit.rect(for: layout.size, in: size)
                ctx.setFillColor(RinkRenderer.surround)
                ctx.fill(CGRect(origin: .zero, size: size))
                RinkRenderer.draw(in: ctx, rect: rect, layout: layout)
                ctx.translateBy(x: rect.minX, y: rect.minY)
                AnnotationRenderer.draw(annotations, in: ctx, space: VideoSpace(size: rect.size))
            }
        }
    }
}

enum BoardExport {
    /// The board as a PNG; `annotations` defaults to the first step.
    static func shareImage(of board: Board, annotations: [Annotation]? = nil) {
        let shown = annotations ?? AnnotationCoding.decode(board.annotationsData)
        guard let image = RinkRenderer.image(width: 2400, annotations: shown, layout: board.layout),
              let data = UIImage(cgImage: image).pngData() else { return }
        ExportCenter.shared.share(data: data, fileName: ExportCenter.fileName(for: board.title, extension: "png"))
    }
}
