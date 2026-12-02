import SwiftUI

/// Plays a playlist at a team meeting: one clip after another, full screen,
/// drawings on, controls hidden until the screen is touched. On a TV or
/// projector (AirPlay or cable) the iPad screen is mirrored as is.
struct PresentationView: View {
    let clips: [any Analyzable]
    let startIndex: Int
    let onClose: () -> Void

    @State private var index = 0
    @State private var controller = PlayerController()
    @State private var store = AnnotationStore()
    @State private var interaction: AnnotationInteraction
    @State private var showsControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var advanceTask: Task<Void, Never>?

    /// Pause on the last frame before the next clip starts.
    private static let pauseBetween: Duration = .seconds(1.5)

    init(clips: [any Analyzable], startIndex: Int, onClose: @escaping () -> Void) {
        self.clips = clips
        self.startIndex = startIndex
        self.onClose = onClose
        let store = AnnotationStore()
        _store = State(initialValue: store)
        _interaction = State(initialValue: AnnotationInteraction(store: store, tools: ToolState()))
    }

    private var clip: (any Analyzable)? { clips.indices.contains(index) ? clips[index] : nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                let rect = VideoFit.rect(for: controller.naturalSize, in: geo.size)
                if controller.isReady {
                    ZStack(alignment: .topLeading) {
                        PlayerSurface(player: controller.player)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                        AnnotationCanvas(interaction: interaction, showsSelection: false)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    }
                } else if let error = controller.loadError {
                    Text(error)
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { toggleControls() }

            if showsControls { controls.transition(.opacity) }
        }
        .background { shortcuts }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            index = min(max(startIndex, 0), max(clips.count - 1, 0))
            await load()
            scheduleHide()
        }
        .onDisappear {
            advanceTask?.cancel()
            hideTask?.cancel()
            controller.tearDown()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: controller.isPlaying) { _, playing in
            guard !playing, controller.isReady, controller.currentTime >= controller.duration - 0.15 else { return }
            advanceTask?.cancel()
            advanceTask = Task {
                try? await Task.sleep(for: Self.pauseBetween)
                guard !Task.isCancelled else { return }
                if index < clips.count - 1 {
                    await go(to: index + 1)
                } else {
                    withAnimation { showsControls = true }
                }
            }
        }
    }

    private var controls: some View {
        VStack {
            HStack(spacing: Theme.Space.m) {
                ToolButton(systemImage: "xmark", label: "Close") { onClose() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(clip?.displayTitle ?? "")
                        .font(Theme.Font.label)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(1)
                    Text(verbatim: "\(index + 1) / \(clips.count)")
                        .font(Theme.Font.timecodeSmall)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer()
            }
            .padding(.horizontal, Theme.Space.m)
            .frame(height: Theme.Size.barHeight)
            .background(Theme.Palette.chrome.opacity(0.85))

            Spacer()

            HStack(spacing: Theme.Space.l) {
                ToolButton(systemImage: "backward.end.fill", label: "Previous clip") { Task { await go(to: index - 1) } }
                    .disabled(index == 0)
                ToolButton(systemImage: controller.isPlaying ? "pause.fill" : "play.fill",
                           label: controller.isPlaying ? "Pause" : "Play", size: 52) { togglePlay() }
                ToolButton(systemImage: "forward.end.fill", label: "Next clip") { Task { await go(to: index + 1) } }
                    .disabled(index >= clips.count - 1)
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.s)
            .background(Theme.Palette.chrome.opacity(0.85), in: Capsule())
            .padding(.bottom, Theme.Space.xl)
        }
    }

    /// Keyboard (iPad with keyboard or a presenter remote): space, arrows, escape.
    private var shortcuts: some View {
        ZStack {
            Button("Play") { togglePlay() }.keyboardShortcut(.space, modifiers: [])
            Button("Previous clip") { Task { await go(to: index - 1) } }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next clip") { Task { await go(to: index + 1) } }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Close") { onClose() }.keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func load() async {
        guard let clip, let url = clip.mediaURL else { return }
        store.load(AnnotationCoding.decode(clip.annotationsData))
        interaction.currentTime = { [controller] in controller.currentTime }
        await controller.load(url: url, window: clip.playWindow)
        interaction.videoSize = controller.naturalSize
        controller.play()
    }

    private func go(to newIndex: Int) async {
        guard clips.indices.contains(newIndex) else { return }
        advanceTask?.cancel()
        controller.pause()
        index = newIndex
        await load()
    }

    private func togglePlay() {
        advanceTask?.cancel()
        controller.togglePlay()
        scheduleHide()
    }

    private func toggleControls() {
        withAnimation(.easeOut(duration: 0.2)) { showsControls.toggle() }
        if showsControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, controller.isPlaying else { return }
            withAnimation(.easeOut(duration: 0.3)) { showsControls = false }
        }
    }
}
