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
    @Query(sort: \Board.updatedAt, order: .reverse) private var boards: [Board]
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
                            Button { open = board } label: { tile(board) }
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

    private func tile(_ board: Board) -> some View {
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

    private func create() {
        let board = Board(title: String(localized: "Board \(boards.count + 1)"))
        context.insert(board)
        try? context.save()
        open = board
    }

    private func duplicate(_ board: Board) {
        let copy = Board(title: String(localized: "\(board.title) (copy)"))
        copy.annotationsData = board.annotationsData
        copy.stepsData = board.stepsData
        copy.layoutRaw = board.layoutRaw
        context.insert(copy)
        try? context.save()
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
