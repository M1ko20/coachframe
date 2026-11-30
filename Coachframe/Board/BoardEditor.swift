import CoreImage
import SwiftData
import SwiftUI

/// Full-screen tactics board: the drawing tools over an empty rink, with
/// recording a spoken explanation and exporting an image.
struct BoardEditor: View {
    let board: Board
    let onClose: () -> Void

    @Environment(\.modelContext) private var context
    @State private var store: AnnotationStore
    @State private var tools: ToolState
    @State private var interaction: AnnotationInteraction
    @State private var recorder = AnalysisRecorder()
    @State private var notice: String?
    @State private var renaming = false
    @State private var newTitle = ""
    @AppStorage("fingerDraws") private var fingerDraws = true

    /// Pixel size of a recorded board analysis.
    private static let recordingWidth = 1920

    init(board: Board, onClose: @escaping () -> Void) {
        self.board = board
        self.onClose = onClose
        let store = AnnotationStore(annotations: AnnotationCoding.decode(board.annotationsData))
        let tools = ToolState()
        _store = State(initialValue: store)
        _tools = State(initialValue: tools)
        _interaction = State(initialValue: AnnotationInteraction(store: store, tools: tools))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                ToolRail(store: store, tools: tools, available: Tool.boardTools)
                Rectangle().fill(Theme.Palette.separator).frame(width: 1)
                stage
            }
        }
        .background(Theme.Palette.stage)
        .overlay(alignment: .top) {
            if let notice {
                Text(notice)
                    .font(Theme.Font.label)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.vertical, Theme.Space.s)
                    .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                    .padding(.top, Theme.Size.barHeight + Theme.Space.m)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { ExportBanner() }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .alert(interaction.textPrompt?.editing == nil ? "Add text" : "Edit text",
               isPresented: Binding(get: { interaction.textPrompt != nil },
                                    set: { if !$0 { interaction.textPrompt = nil } })) {
            TextField("Text", text: Binding(get: { interaction.textPrompt?.text ?? "" },
                                            set: { interaction.textPrompt?.text = $0 }))
            Button("Cancel", role: .cancel) { interaction.textPrompt = nil }
            Button("Done") { interaction.commitText() }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    board.title = title
                    try? context.save()
                }
            }
        }
        .onAppear {
            interaction.videoSize = RinkRenderer.size
            store.onChange = { [board, context] annotations in
                board.annotationsData = AnnotationCoding.encode(annotations)
                board.updatedAt = .now
                try? context.save()
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: Theme.Space.s) {
            ToolButton(systemImage: "chevron.left", label: "Close") { close() }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(recorder.phase == .finishing)
            Button {
                newTitle = board.title
                renaming = true
            } label: {
                Text(board.title)
                    .font(Theme.Font.label)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                    .frame(minHeight: Theme.Size.touch)
            }
            .buttonStyle(.plain)
            Spacer()
            if recorder.isRecording || recorder.phase == .finishing {
                Circle().fill(Theme.Palette.recording).frame(width: 10, height: 10)
                if let start = recorder.startedAt {
                    TimelineView(.periodic(from: start, by: 0.5)) { timeline in
                        Text(FrameMath.timecode(timeline.date.timeIntervalSince(start)))
                            .font(Theme.Font.timecode)
                            .foregroundStyle(Theme.Palette.textPrimary)
                    }
                }
                Button { Task { await finishRecording(share: true) } } label: {
                    if recorder.phase == .finishing { ProgressView().tint(.white) } else { Text("Stop recording") }
                }
                .buttonStyle(PrimaryButtonStyle(tint: Theme.Palette.recording, foreground: .white))
                .keyboardShortcut("r", modifiers: [])
                .disabled(recorder.phase == .finishing)
            } else {
                ToolButton(systemImage: "record.circle", label: "Record analysis") { startRecording() }
                    .keyboardShortcut("r", modifiers: [])
                    .disabled(recorder.phase != .idle)
                ToolButton(systemImage: "square.and.arrow.up", label: "Export image") { BoardExport.shareImage(of: board) }
                    .keyboardShortcut("e", modifiers: .command)
                BarDivider()
            }
            ToolButton(systemImage: "applepencil", label: fingerDraws ? "Draw only with Apple Pencil" : "Draw with finger too",
                       isActive: !fingerDraws, activeStyle: .tinted) { fingerDraws.toggle() }
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(height: Theme.Size.barHeight)
        .background(Theme.Palette.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.separator).frame(height: 1) }
    }

    private var stage: some View {
        GeometryReader { geo in
            let layout = BoardLayout(stage: geo.size)
            ZStack(alignment: .topLeading) {
                Theme.Palette.stage
                ZStack(alignment: .topLeading) {
                    BoardPreview(annotations: [])
                    AnnotationCanvas(interaction: interaction)
                }
                .frame(width: layout.board.width, height: layout.board.height)
                .rotationEffect(layout.isRotated ? .degrees(90) : .zero)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .allowsHitTesting(false)
                StageInput(
                    onTouch: { handle($0, layout: layout) },
                    onPinch: { _, _ in },
                    onPan: { _ in }
                )
            }
        }
        .padding(Theme.Space.l)
    }

    private func handle(_ touch: StageTouch, layout: BoardLayout) {
        let point = layout.boardPoint(touch.location)
        let space = VideoSpace(size: layout.board)
        switch touch.phase {
        case .began:
            guard touch.isPencil || fingerDraws else { return }
            interaction.begin(at: point, space: space)
        case .moved:
            interaction.update(to: point, space: space)
        case .ended:
            interaction.end(at: point, space: space, tapCount: touch.tapCount)
        case .cancelled:
            interaction.cancel()
        }
    }

    private func show(_ message: String) {
        notice = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if notice == message { notice = nil }
        }
    }

    // MARK: Recording

    private func startRecording() {
        guard let rink = RinkRenderer.image(width: Self.recordingWidth) else { return }
        let background = CIImage(cgImage: rink)
        Task {
            do {
                try await recorder.start(
                    videoSize: CGSize(width: rink.width, height: rink.height),
                    frame: { background },
                    overlay: { [interaction] in interaction.visibleAnnotations }
                )
                if !recorder.hasVoice { show(String(localized: "Microphone access is off; recording without voice.")) }
            } catch {
                show(error.localizedDescription)
            }
        }
    }

    private func finishRecording(share: Bool) async {
        do {
            let file = try await recorder.stop()
            defer { try? FileManager.default.removeItem(at: file) }
            let clip = try await Clip.saveAnalysis(file, title: String(localized: "Analysis: \(board.title)"),
                                                   match: nil, context: context)
            if share, let path = clip.videoPath {
                ExportCenter.shared.share(file: MediaStore.url(for: path), title: clip.title)
            }
            show(String(localized: "Analysis saved to Clips."))
        } catch {
            show(error.localizedDescription)
        }
    }

    private func close() {
        if recorder.isRecording {
            Task {
                await finishRecording(share: false)
                onClose()
            }
        } else {
            onClose()
        }
    }
}

/// Where the rink sits on the stage. On a tall stage (iPhone or iPad in portrait)
/// the rink is turned a quarter clockwise so it fills as much of the screen as it can.
struct BoardLayout: Equatable {
    let stage: CGSize
    /// The rink's own size on screen before turning.
    let board: CGSize
    let isRotated: Bool

    init(stage: CGSize) {
        self.stage = stage
        let upright = VideoFit.rect(for: RinkRenderer.size, in: stage).size
        let turned = VideoFit.rect(for: RinkRenderer.size, in: CGSize(width: stage.height, height: stage.width)).size
        isRotated = turned.width * turned.height > upright.width * upright.height * 1.01
        board = isRotated ? turned : upright
    }

    /// A stage point in the rink's own (unturned) coordinates.
    func boardPoint(_ point: CGPoint) -> CGPoint {
        let dx = point.x - stage.width / 2
        let dy = point.y - stage.height / 2
        // Undo a 90° clockwise turn: screen (x, y) comes from board (y, -x).
        let (x, y) = isRotated ? (dy, -dx) : (dx, dy)
        return CGPoint(x: x + board.width / 2, y: y + board.height / 2)
    }
}
