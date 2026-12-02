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
    @State private var steps: BoardSteps
    @State private var player = BoardPlayer()

    /// Pixel size of a recorded board analysis.
    private static let recordingWidth = 1920

    init(board: Board, onClose: @escaping () -> Void) {
        self.board = board
        self.onClose = onClose
        let steps = BoardSteps(board.steps)
        _steps = State(initialValue: steps)
        let store = AnnotationStore(annotations: steps.steps[0])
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
                    .disabled(player.isPlaying)
                Rectangle().fill(Theme.Palette.separator).frame(width: 1)
                VStack(spacing: 0) {
                    stage
                    Rectangle().fill(Theme.Palette.separator).frame(height: 1)
                    stepsBar
                }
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
        #if DEBUG
        .task {
            // `-boardStep <n>`: opens step n (1-based), e.g. the one with the passes drawn.
            let step = UserDefaults.standard.integer(forKey: "boardStep")
            if step > 1 { selectStep(step - 1) }
            if UserDefaults.standard.bool(forKey: "playBoard") {
                try? await Task.sleep(for: .seconds(1))
                togglePlayback()
            }
        }
        #endif
        .onAppear {
            interaction.videoSize = board.layout.size
            store.onChange = { [board, context, steps] annotations in
                steps.setCurrent(annotations)
                board.steps = steps.steps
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
                rinkMenu
                ToolButton(systemImage: "square.and.arrow.up", label: "Export image") {
                    BoardExport.shareImage(of: board, annotations: store.annotations)
                }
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

    private var rinkMenu: some View {
        Menu {
            Picker(selection: Binding(get: { board.layout }, set: { setLayout($0) })) {
                Label("Whole rink", systemImage: "rectangle.split.2x1").tag(RinkLayout.full)
                Label("Half rink", systemImage: "square").tag(RinkLayout.half)
            } label: {
                Text("Rink")
            }
        } label: {
            Image(systemName: board.layout == .full ? "rectangle.split.2x1" : "square")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Rink"))
        .disabled(player.isPlaying)
    }

    private var stage: some View {
        GeometryReader { geo in
            let layout = BoardLayout(stage: geo.size, rink: board.layout.size)
            ZStack(alignment: .topLeading) {
                Theme.Palette.stage
                ZStack(alignment: .topLeading) {
                    BoardPreview(annotations: [], layout: board.layout)
                    // Numbers stay upright when the rink is turned.
                    let upright: CGFloat = layout.isRotated ? -.pi / 2 : 0
                    if player.isPlaying {
                        TimelineView(.animation) { timeline in
                            AnnotationCanvas(interaction: interaction, override: player.frame(at: timeline.date).annotations,
                                             labelRotation: upright)
                        }
                    } else {
                        AnnotationCanvas(interaction: interaction, labelRotation: upright)
                    }
                }
                .frame(width: layout.board.width, height: layout.board.height)
                .rotationEffect(layout.isRotated ? .degrees(90) : .zero)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .allowsHitTesting(false)
                StageInput(
                    onTouch: { if !player.isPlaying { handle($0, layout: layout) } },
                    onPinch: { _, _ in },
                    onPan: { _ in }
                )
            }
        }
        .padding(Theme.Space.l)
    }

    // MARK: Steps

    /// Steps of a play: the players move from one to the next when it plays.
    private var stepsBar: some View {
        HStack(spacing: Theme.Space.xs) {
            ToolButton(systemImage: player.isPlaying ? "stop.fill" : "play.fill",
                       label: player.isPlaying ? "Stop playback" : "Play the steps") { togglePlayback() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(steps.steps.count < 2)
            BarDivider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.xs) {
                    ForEach(steps.steps.indices, id: \.self) { index in
                        Button { selectStep(index) } label: {
                            Text(verbatim: "\(index + 1)")
                                .font(Theme.Font.timecode)
                                .foregroundStyle(index == steps.current ? Theme.Palette.onAccent : Theme.Palette.textPrimary)
                                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                                .background(index == steps.current ? Theme.Palette.accent : Theme.Palette.control,
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Step \(index + 1)"))
                        .contextMenu {
                            if steps.steps.count > 1 {
                                Button(role: .destructive) { deleteStep(index) } label: {
                                    Label("Delete step", systemImage: "trash")
                                }
                            }
                        }
                    }
                    ToolButton(systemImage: "plus", label: "Add step") { addStep() }
                }
            }
            .disabled(player.isPlaying)
            if steps.steps.count == 1 {
                (board.isDraft ? Text("A sketch with one step is not saved. Add a step to keep the board.")
                               : Text("Add a step, move the players, then play."))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(2)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 0)
            speedMenu
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(height: Theme.Size.barHeight)
        .background(Theme.Palette.chrome)
    }

    /// Playback speed, kept with the board. Works while it plays too.
    private var speedMenu: some View {
        Menu {
            Picker(selection: Binding(get: { board.playbackSpeed }, set: { setSpeed($0) })) {
                ForEach(BoardPlayer.speeds, id: \.self) { speed in
                    Text(Self.speedLabel(speed)).tag(speed)
                }
            } label: {
                Text("Playback speed")
            }
        } label: {
            Text(Self.speedLabel(board.playbackSpeed))
                .font(Theme.Font.timecode)
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(minWidth: Theme.Size.touch, minHeight: Theme.Size.touch)
                .padding(.horizontal, Theme.Space.xs)
                .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .accessibilityLabel(Text("Playback speed"))
        .disabled(steps.steps.count < 2)
    }

    static func speedLabel(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    private func setSpeed(_ speed: Double) {
        board.playbackSpeed = speed
        player.setSpeed(speed)
        try? context.save()
    }

    private func selectStep(_ index: Int) {
        steps.select(index)
        store.load(steps.steps[steps.current])
    }

    private func addStep() {
        steps.addAfterCurrent()
        saveSteps()
        store.load(steps.steps[steps.current])
    }

    private func deleteStep(_ index: Int) {
        steps.delete(index)
        saveSteps()
        store.load(steps.steps[steps.current])
    }

    private func saveSteps() {
        board.steps = steps.steps
        board.updatedAt = .now
        try? context.save()
    }

    private func togglePlayback() {
        if player.isPlaying {
            player.stop()
            return
        }
        player.setSpeed(board.playbackSpeed)
        player.play(steps.steps)
        Task {
            // The speed can change while it plays, so watch for the end instead of timing it.
            while player.isPlaying, !player.isFinished {
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(300))
            if player.isFinished { player.stop() }
        }
    }

    private func setLayout(_ layout: RinkLayout) {
        board.layout = layout
        interaction.videoSize = layout.size
        board.updatedAt = .now
        try? context.save()
    }

    private func handle(_ touch: StageTouch, layout: BoardLayout) {
        let point = layout.boardPoint(touch.location)
        let space = VideoSpace(size: layout.board)
        switch touch.phase {
        case .began:
            // Players and the ball move with a finger too, even when only the Pencil draws.
            guard touch.isPencil || fingerDraws || interaction.token(at: point, space: space) != nil else { return }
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
        guard let rink = RinkRenderer.image(width: Self.recordingWidth, layout: board.layout) else { return }
        let background = CIImage(cgImage: rink)
        Task {
            do {
                try await recorder.start(
                    videoSize: CGSize(width: rink.width, height: rink.height),
                    frame: { background },
                    overlay: { [interaction, player] in
                        player.isPlaying ? player.frame().annotations : interaction.visibleAnnotations
                    }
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
        if board.teamID != nil {
            // Shared in a team: the last one to save wins.
            let board = board
            Task { await TeamStore.shared.push(board) }
        }
        if recorder.isRecording {
            Task {
                await finishRecording(share: false)
                closeAndKeepOrDiscard()
            }
        } else {
            closeAndKeepOrDiscard()
        }
    }

    /// A new board with one step is a quick sketch: it goes away on close.
    /// With two or more steps it stays in the library from now on.
    private func closeAndKeepOrDiscard() {
        onClose()
        guard board.isDraft else { return }
        if steps.steps.count < 2 {
            let board = board, context = context
            Task {
                // After the editor has gone, so nothing on screen still shows it.
                try? await Task.sleep(for: .milliseconds(600))
                context.delete(board)
                try? context.save()
            }
        } else {
            board.isDraft = false
            try? context.save()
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

    init(stage: CGSize, rink: CGSize = RinkRenderer.size) {
        self.stage = stage
        let upright = VideoFit.rect(for: rink, in: stage).size
        let turned = VideoFit.rect(for: rink, in: CGSize(width: stage.height, height: stage.width)).size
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

/// The steps of a board being edited and which one is on screen.
@Observable
final class BoardSteps {
    private(set) var steps: [[Annotation]]
    private(set) var current = 0

    init(_ steps: [[Annotation]]) {
        self.steps = steps.isEmpty ? [[]] : steps
    }

    func setCurrent(_ annotations: [Annotation]) { steps[current] = annotations }

    func select(_ index: Int) {
        guard steps.indices.contains(index) else { return }
        current = index
    }

    /// A copy of the current step right after it (same ids, so the players move between them).
    func addAfterCurrent() {
        steps.insert(steps[current], at: current + 1)
        current += 1
    }

    func delete(_ index: Int) {
        guard steps.count > 1, steps.indices.contains(index) else { return }
        steps.remove(at: index)
        if current >= index { current = max(0, current - 1) }
    }
}
