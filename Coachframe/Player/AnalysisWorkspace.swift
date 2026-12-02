import SwiftData
import SwiftUI

/// Full-screen analysis: video with the drawing layer, tool rail, timeline,
/// frame scrubber and transport. Records analyses and exports for players.
struct AnalysisWorkspace: View {
    let item: any Analyzable
    let onClose: () -> Void

    @Environment(\.modelContext) private var context
    @State private var controller = PlayerController()
    @State private var store: AnnotationStore
    @State private var tools: ToolState
    @State private var interaction: AnnotationInteraction
    @State private var recorder = AnalysisRecorder()
    @State private var showsTools = true
    @State private var showsScrubber = true
    @State private var zoom = StageZoom()
    @State private var route = TouchRoute()
    @State private var notice: String?
    @State private var showsHighlights = false
    @State private var highlightTypes: Set<String> = []
    @State private var showsStats = false
    @State private var editsMarkers = false
    @State private var tracking: Task<Void, Never>?
    @State private var trim: TrimSelection?
    @AppStorage("fingerDraws") private var fingerDraws = true
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    /// iPhone in portrait (or a narrow iPad window): fewer buttons in the bars, the rest in a menu.
    private var isNarrow: Bool { widthClass == .compact }

    init(item: any Analyzable, onClose: @escaping () -> Void) {
        self.item = item
        self.onClose = onClose
        let store = AnnotationStore()
        let tools = ToolState()
        _store = State(initialValue: store)
        _tools = State(initialValue: tools)
        _interaction = State(initialValue: AnnotationInteraction(store: store, tools: tools))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                if showsTools {
                    ToolRail(store: store, tools: tools)
                    Rectangle().fill(Theme.Palette.separator).frame(width: 1)
                }
                stage
            }
            Rectangle().fill(Theme.Palette.separator).frame(height: 1)
            VStack(spacing: 0) {
                PlaybackTimeline(controller: controller, markers: trim == nil ? item.markerTimes : [],
                                 loopRange: controller.loopRange)
                    .frame(height: Theme.Size.timelineHeight)
                    .padding(.horizontal, Theme.Space.s)
                if trim != nil {
                    TrimBar(selection: Binding(get: { trim ?? TrimSelection(clip: 0...1, fileDuration: 1) },
                                               set: { trim = $0; controller.loopRange = $0.inPoint...$0.outPoint }),
                            onScrub: { controller.pause(); controller.seek(to: $0) },
                            onCancel: { Task { await endTrim(save: false) } },
                            onDone: { Task { await endTrim(save: true) } })
                    Rectangle().fill(Theme.Palette.separator).frame(height: 1)
                }
                if showsScrubber && heightClass != .compact {
                    FrameScrubber(controller: controller)
                        .frame(height: Theme.Size.scrubberHeight)
                }
                TransportBar(controller: controller, isCompact: isNarrow)
            }
            .background(Theme.Palette.chrome)
        }
        .background(Theme.Palette.stage)
        .overlay(alignment: .bottom) { ExportBanner().padding(.bottom, 120) }
        .overlay(alignment: .top) { noticeView }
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
        .sheet(isPresented: $showsHighlights) {
            if let match = item as? Match {
                HighlightsSheet(match: match, onDone: { clip in
                    show(String(localized: "Highlights saved to Clips: \(clip.title)"))
                }, initialTypes: highlightTypes)
            }
        }
        .sheet(isPresented: $showsStats) {
            if let match = item as? Match {
                MatchStatsSheet(match: match) { typeID in
                    highlightTypes = [typeID]
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        showsHighlights = true
                    }
                }
            }
        }
        .sheet(isPresented: $editsMarkers) { MarkerTypesEditor() }
        .task {
            await load()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "startTrim"), let clip = item as? Clip { await beginTrim(clip) }
            if UserDefaults.standard.bool(forKey: "openStats") { showsStats = true }
            // Recording starts first, so a scripted drawing (-demoDraw) ends up in the analysis.
            let seconds = UserDefaults.standard.double(forKey: "autoRecord")
            if seconds > 0 {
                try? await Task.sleep(for: .milliseconds(800))
                startRecording()
            }
            await runPromoScript()
            if seconds > 0 {
                controller.play()
                try? await Task.sleep(for: .seconds(seconds))
                await finishRecording(share: true)
            }
            #endif
        }
        .onDisappear {
            tracking?.cancel()
            controller.tearDown()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        Group {
            if isNarrow { narrowTopBar } else { wideTopBar }
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(height: Theme.Size.barHeight)
        .background(Theme.Palette.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.separator).frame(height: 1) }
    }

    private var narrowTopBar: some View {
        HStack(spacing: Theme.Space.xs) {
            ToolButton(systemImage: "chevron.left", label: "Close") { close() }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(recorder.phase == .finishing)
            Spacer(minLength: 0)
            if recorder.isRecording || recorder.phase == .finishing {
                recordingControls
            } else if trim == nil {
                ToolButton(systemImage: "record.circle", label: "Record analysis") { startRecording() }
                    .keyboardShortcut("r", modifiers: [])
                    .disabled(!controller.isReady || recorder.phase != .idle)
                ToolButton(systemImage: "square.and.arrow.up", label: "Export video") { ExportCenter.shared.export(item) }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(!controller.isReady || ExportCenter.shared.isBusy)
                moreMenu
            }
            ToolButton(systemImage: "pencil.tip.crop.circle", label: showsTools ? "Hide drawing tools" : "Show drawing tools",
                       isActive: showsTools, activeStyle: .tinted) { withAnimation(.snappy(duration: 0.2)) { showsTools.toggle() } }
                .keyboardShortcut("d", modifiers: [])
        }
    }

    /// Everything the narrow bar has no room for.
    private var moreMenu: some View {
        Menu {
            if let match = markerMatch {
                MarkerMenuItems(onAdd: { addMarker($0, clip: $1, to: match) },
                                onHighlights: item is Match ? { openHighlights() } : nil,
                                onStats: item is Match ? { showsStats = true } : nil,
                                onEdit: { editsMarkers = true })
            }
            Section {
                if let clip = item as? Clip, clip.playWindow != nil {
                    Button { Task { await beginTrim(clip) } } label: { Label("Trim clip", systemImage: "scissors") }
                        .disabled(!controller.isReady)
                }
                Toggle(isOn: Binding(get: { !fingerDraws }, set: { fingerDraws = !$0 })) {
                    Label("Draw only with Apple Pencil", systemImage: "applepencil")
                }
                if heightClass != .compact {
                    Toggle(isOn: $showsScrubber) { Label("Frame scrubber", systemImage: "ruler") }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More"))
    }

    private var wideTopBar: some View {
        HStack(spacing: Theme.Space.s) {
            ToolButton(systemImage: "chevron.left", label: "Close") { close() }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(recorder.phase == .finishing)
            Text(item.displayTitle)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
            Spacer()
            if recorder.isRecording || recorder.phase == .finishing {
                recordingControls
            } else if trim == nil {
                if let clip = item as? Clip, clip.playWindow != nil {
                    ToolButton(systemImage: "scissors", label: "Trim clip") { Task { await beginTrim(clip) } }
                        .keyboardShortcut("t", modifiers: [])
                        .disabled(!controller.isReady)
                }
                if let match = markerMatch {
                    MarkerMenu(onAdd: { addMarker($0, clip: $1, to: match) },
                               onHighlights: item is Match ? { openHighlights() } : nil,
                               onStats: item is Match ? { showsStats = true } : nil,
                               onEdit: { editsMarkers = true })
                }
                ToolButton(systemImage: "record.circle", label: "Record analysis") { startRecording() }
                    .keyboardShortcut("r", modifiers: [])
                    .disabled(!controller.isReady || recorder.phase != .idle)
                ToolButton(systemImage: "square.and.arrow.up", label: "Export video") { ExportCenter.shared.export(item) }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(!controller.isReady || ExportCenter.shared.isBusy)
                BarDivider()
            }
            if showsTools {
                ToolButton(systemImage: "applepencil", label: fingerDraws ? "Draw only with Apple Pencil" : "Draw with finger too",
                           isActive: !fingerDraws, activeStyle: .tinted) { fingerDraws.toggle() }
            }
            ToolButton(systemImage: "pencil.tip.crop.circle", label: showsTools ? "Hide drawing tools" : "Show drawing tools",
                       isActive: showsTools, activeStyle: .tinted) { withAnimation(.snappy(duration: 0.2)) { showsTools.toggle() } }
                .keyboardShortcut("d", modifiers: [])
            ToolButton(systemImage: "ruler", label: showsScrubber ? "Hide frame scrubber" : "Show frame scrubber",
                       isActive: showsScrubber, activeStyle: .tinted) { showsScrubber.toggle() }
                .keyboardShortcut("s", modifiers: [])
        }
    }

    private var recordingControls: some View {
        HStack(spacing: Theme.Space.m) {
            Circle().fill(Theme.Palette.recording).frame(width: 10, height: 10)
            if let start = recorder.startedAt {
                TimelineView(.periodic(from: start, by: 0.5)) { timeline in
                    Text(FrameMath.timecode(timeline.date.timeIntervalSince(start)))
                        .font(Theme.Font.timecode)
                        .foregroundStyle(Theme.Palette.textPrimary)
                }
            }
            if !recorder.hasVoice {
                Image(systemName: "mic.slash")
                    .foregroundStyle(Theme.Palette.warning)
                    .help(Text("Microphone access is off; recording without voice."))
            }
            Button { Task { await finishRecording(share: true) } } label: {
                if recorder.phase == .finishing { ProgressView().tint(.white) } else { Text("Stop recording") }
            }
            .buttonStyle(PrimaryButtonStyle(tint: Theme.Palette.recording, foreground: .white))
            .keyboardShortcut("r", modifiers: [])
            .disabled(recorder.phase == .finishing)
        }
        .padding(.trailing, Theme.Space.s)
    }

    @ViewBuilder
    private var noticeView: some View {
        if let notice {
            Text(notice)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.textPrimary)
                .padding(.horizontal, Theme.Space.l)
                .padding(.vertical, Theme.Space.s)
                .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                .padding(.top, Theme.Size.barHeight + Theme.Space.m)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    private func show(_ message: String) {
        withAnimation { notice = message }
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation { if notice == message { notice = nil } }
        }
    }

    // MARK: Stage

    private var stage: some View {
        GeometryReader { geo in
            let rect = VideoFit.rect(for: controller.naturalSize, in: geo.size)
            ZStack(alignment: .topLeading) {
                Theme.Palette.stage
                if controller.isReady {
                    ZStack(alignment: .topLeading) {
                        PlayerSurface(player: controller.player)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                        AnnotationCanvas(interaction: interaction, showsSelection: showsTools)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .scaleEffect(zoom.scale, anchor: .topLeading)
                    .offset(zoom.offset)
                    .allowsHitTesting(false)

                    StageInput(
                        onTouch: { handle($0, rect: rect, stage: geo.size) },
                        onPinch: { factor, anchor in zoom.zoom(by: factor, anchor: anchor, in: geo.size) },
                        onPan: { delta in if zoom.isZoomed { zoom.pan(by: delta, in: geo.size) } }
                    )

                    if zoom.isZoomed {
                        Button { withAnimation(.snappy(duration: 0.2)) { zoom = StageZoom() } } label: {
                            Text(verbatim: String(format: "%.1f×", zoom.scale))
                                .font(Theme.Font.timecodeSmall)
                                .foregroundStyle(Theme.Palette.textPrimary)
                                .padding(.horizontal, Theme.Space.m)
                                .frame(minHeight: Theme.Size.touch)
                                .background(Theme.Palette.control.opacity(0.9),
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Reset zoom"))
                        .padding(Theme.Space.m)
                        .frame(maxWidth: .infinity, alignment: .topTrailing)
                    }
                } else if let error = controller.loadError {
                    Text(error)
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onChange(of: geo.size) { zoom = StageZoom() }
        }
        .clipped()
    }

    /// One finger or the Pencil: draws (Pencil always, finger unless Pencil-only),
    /// pans when zoomed, otherwise scrubs frames by dragging and plays/pauses on tap.
    private func handle(_ touch: StageTouch, rect: CGRect, stage: CGSize) {
        let space = VideoSpace(size: rect.size)
        func local(_ p: CGPoint) -> CGPoint {
            let content = zoom.toContent(p)
            return CGPoint(x: content.x - rect.minX, y: content.y - rect.minY)
        }
        switch touch.phase {
        case .began:
            route.start = touch.location
            route.last = touch.location
            route.steppedFrames = 0
            route.moved = false
            if showsTools && (touch.isPencil || fingerDraws) {
                route.kind = .draw
                controller.pause()
                interaction.begin(at: local(touch.location), space: space)
            } else if zoom.isZoomed {
                route.kind = .pan
            } else {
                route.kind = showsTools ? .scrub : .tap
            }
        case .moved:
            if hypot(touch.location.x - route.start.x, touch.location.y - route.start.y) > 8 { route.moved = true }
            switch route.kind {
            case .draw:
                interaction.update(to: local(touch.location), space: space)
            case .pan:
                zoom.pan(by: CGSize(width: touch.location.x - route.last.x, height: touch.location.y - route.last.y), in: stage)
            case .scrub:
                let frames = Int((touch.location.x - route.start.x) / TouchRoute.pointsPerFrame)
                if frames != route.steppedFrames {
                    controller.step(frames: frames - route.steppedFrames)
                    route.steppedFrames = frames
                }
            case .tap:
                break
            }
            route.last = touch.location
        case .ended:
            switch route.kind {
            case .draw:
                interaction.end(at: local(touch.location), space: space, tapCount: touch.tapCount)
            case .pan, .scrub, .tap:
                if !route.moved { controller.togglePlay() }
            }
        case .cancelled:
            if route.kind == .draw { interaction.cancel() }
        }
    }

    // MARK: Loading and closing

    private func load() async {
        store.load(AnnotationCoding.decode(item.annotationsData))
        store.onChange = { [item, context] annotations in
            item.annotationsData = AnnotationCoding.encode(annotations)
            try? context.save()
        }
        interaction.currentTime = { [controller] in controller.currentTime }
        interaction.onSpotlight = { point in startSpotlight(at: point) }
        guard let url = item.mediaURL else { return }
        await controller.load(url: url, window: item.playWindow)
        interaction.videoSize = controller.naturalSize
    }

    private func close() {
        if recorder.isRecording {
            Task {
                await finishRecording(share: false)
                closeNow()
            }
        } else {
            closeNow()
        }
    }

    private func closeNow() {
        controller.tearDown()
        item.workspaceDidClose()
        onClose()
    }

    // MARK: Trimming a clip

    private func beginTrim(_ clip: Clip) async {
        guard let url = clip.mediaURL else { return }
        let fileDuration = await MediaStore.duration(of: url)
        let selection = TrimSelection(clip: clip.start...clip.end, fileDuration: fileDuration)
        controller.pause()
        await controller.load(url: url, window: selection.window)
        trim = selection
        controller.loopRange = selection.inPoint...selection.outPoint
        controller.seek(to: selection.inPoint)
    }

    private func endTrim(save: Bool) async {
        guard let selection = trim, let clip = item as? Clip, let url = clip.mediaURL else { return }
        if save {
            clip.start = selection.fileRange.lowerBound
            clip.end = selection.fileRange.upperBound
            try? context.save()
        }
        trim = nil
        controller.loopRange = nil
        controller.pause()
        await controller.load(url: url, window: clip.playWindow)
    }

    // MARK: Markers

    /// The match whose markers this view shows and adds (a match, or a clip window into one).
    private var markerMatch: Match? {
        if let match = item as? Match { return match }
        if let clip = item as? Clip, clip.playWindow != nil { return clip.match }
        return nil
    }

    /// Adds a marker at the playhead; with a length, also saves its clip (ending a moment after it).
    private func addMarker(_ type: MarkerType, clip length: ClipLength?, to match: Match) {
        let time = (item.playWindow?.lowerBound ?? 0) + controller.currentTime
        context.insert(Marker(match: match, time: time, type: type))
        let timecode = FrameMath.timecode(time)
        guard let length,
              let window = MarkerClipWindow.window(at: time, length: length.seconds,
                                                   after: LiveSession.markerClipAfter,
                                                   duration: max(match.duration, controller.duration + (item.playWindow?.lowerBound ?? 0)))
        else {
            try? context.save()
            show(type.name + " · " + FrameMath.timecode(controller.currentTime))
            return
        }
        let clip = Clip(title: "\(type.name) \(timecode)", match: match, videoPath: nil,
                        start: window.lowerBound, end: window.upperBound)
        context.insert(clip)
        try? context.save()
        show(String(localized: "Saved to Clips: \(type.name) \(timecode), \(length.rawValue) s"))
        Task {
            guard let url = match.mediaURL else { return }
            clip.thumbnailPath = await MediaStore.makeThumbnail(for: url, at: clip.start + clip.duration / 2)
            try? context.save()
        }
    }

    #if DEBUG
    /// Simulator promo recordings: seek, draw, spotlight, play (see `DebugSeed`).
    private func runPromoScript() async {
        let defaults = UserDefaults.standard
        let seek = defaults.double(forKey: "seekTo")
        if seek > 0 {
            controller.seek(to: seek)
            try? await Task.sleep(for: .milliseconds(1200))
        }
        if defaults.bool(forKey: "demoDraw") {
            await DebugSeed.drawDemo(store: store, tools: tools)
        }
        if let spot = defaults.string(forKey: "demoSpotlight") {
            let parts = spot.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 {
                tools.tool = .spotlight
                try? await Task.sleep(for: .milliseconds(600))
                startSpotlight(at: CGPoint(x: parts[0], y: parts[1]))
                while tracking != nil { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .milliseconds(800))
                // `-holdSpotlight YES` stays on the frame (screenshots); otherwise it plays.
                if !defaults.bool(forKey: "holdSpotlight") { controller.play() }
            }
        }
        if defaults.bool(forKey: "autoPlay") { controller.play() }
    }
    #endif

    // MARK: Spotlight

    /// Follows the tapped player ahead of the playhead and adds a spotlight on them.
    private func startSpotlight(at point: CGPoint) {
        guard tracking == nil, let url = item.mediaURL else { return }
        controller.pause()
        let windowStart = item.playWindow?.lowerBound ?? 0
        let start = windowStart + controller.currentTime
        let end = windowStart + controller.duration
        let style = tools.style(for: .spotlight)
        let anchor = controller.currentTime
        show(String(localized: "Following the player…"))
        tracking = Task {
            defer { tracking = nil }
            do {
                let positions = try await SpotlightTracker.track(url: url, at: point, from: start, until: end)
                let keys = SpotlightTracker.keys(from: positions, windowStart: windowStart,
                                                 radius: spotlightRadius(forWidth: style.width))
                let annotation = Annotation(shape: .spotlight(keys), style: style, anchorTime: anchor)
                store.add(annotation)
                let seconds = (keys.last?.time ?? anchor) - anchor
                if seconds < 0.5 {
                    show(String(localized: "Lost the player right away. Try tapping the middle of their body."))
                } else {
                    show(String(localized: "Spotlight on for \(Int(seconds.rounded())) s. Play to see it."))
                }
            } catch {
                show(error.localizedDescription)
            }
        }
    }

    private func openHighlights() {
        highlightTypes = []
        showsHighlights = true
    }

    // MARK: Recording an analysis

    private func startRecording() {
        controller.beginFrameCapture()
        controller.player.isMuted = true
        Task {
            do {
                try await recorder.start(
                    videoSize: controller.naturalSize,
                    frame: { [controller] in controller.currentFrameImage() },
                    overlay: { [interaction] in interaction.visibleAnnotations.frozen(at: interaction.currentTime()) }
                )
                if !recorder.hasVoice { show(String(localized: "Microphone access is off; recording without voice.")) }
            } catch {
                stopFrameCapture()
                show(error.localizedDescription)
            }
        }
    }

    private func stopFrameCapture() {
        controller.endFrameCapture()
        controller.player.isMuted = false
    }

    private func finishRecording(share: Bool) async {
        do {
            let file = try await recorder.stop()
            stopFrameCapture()
            defer { try? FileManager.default.removeItem(at: file) }
            let clip = try await Clip.saveAnalysis(file, title: String(localized: "Analysis: \(item.displayTitle)"),
                                                   match: (item as? Match) ?? (item as? Clip)?.match, context: context)
            if share, let path = clip.videoPath {
                ExportCenter.shared.share(file: MediaStore.url(for: path), title: clip.title)
            }
            show(String(localized: "Analysis saved to Clips."))
        } catch {
            stopFrameCapture()
            show(error.localizedDescription)
        }
    }
}

/// What the current single touch on the stage is doing.
private final class TouchRoute {
    enum Kind { case draw, pan, scrub, tap }

    /// Finger travel per frame when scrubbing on the video.
    static let pointsPerFrame: CGFloat = 12

    var kind: Kind = .tap
    var start: CGPoint = .zero
    var last: CGPoint = .zero
    var steppedFrames = 0
    var moved = false
}
