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
    var annotationsData: Data?

    init(title: String) {
        self.title = title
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
            BoardPreview(annotations: AnnotationCoding.decode(board.annotationsData))
                .aspectRatio(RinkRenderer.size.width / RinkRenderer.size.height, contentMode: .fit)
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
        context.insert(copy)
        try? context.save()
    }
}

/// The rink with drawings, scaled to the view.
struct BoardPreview: View {
    let annotations: [Annotation]

    var body: some View {
        Canvas { context, size in
            context.withCGContext { ctx in
                let rect = CGRect(origin: .zero, size: size)
                RinkRenderer.draw(in: ctx, rect: rect)
                AnnotationRenderer.draw(annotations, in: ctx, space: VideoSpace(size: size))
            }
        }
    }
}

enum BoardExport {
    static func shareImage(of board: Board) {
        guard let image = RinkRenderer.image(width: 2400, annotations: AnnotationCoding.decode(board.annotationsData)),
              let data = UIImage(cgImage: image).pngData() else { return }
        ExportCenter.shared.share(data: data, fileName: ExportCenter.fileName(for: board.title, extension: "png"))
    }
}
