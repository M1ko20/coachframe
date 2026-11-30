import SwiftData
import SwiftUI

/// Full-screen analysis: video with the drawing layer, tool rail, timeline,
/// frame scrubber and transport.
struct AnalysisWorkspace: View {
    let item: any Analyzable
    let onClose: () -> Void

    @Environment(\.modelContext) private var context
    @State private var controller = PlayerController()
    @State private var store = AnnotationStore()
    @State private var tools = ToolState()
    @State private var showsTools = true
    @State private var showsScrubber = true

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
                PlaybackTimeline(controller: controller, markers: item.markerTimes, loopRange: controller.loopRange)
                    .frame(height: Theme.Size.timelineHeight)
                    .padding(.horizontal, Theme.Space.s)
                if showsScrubber {
                    FrameScrubber(controller: controller)
                        .frame(height: Theme.Size.scrubberHeight)
                }
                TransportBar(controller: controller)
            }
            .background(Theme.Palette.chrome)
        }
        .background(Theme.Palette.stage)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .task { await load() }
        .onDisappear { controller.tearDown() }
    }

    private var topBar: some View {
        HStack(spacing: Theme.Space.s) {
            ToolButton(systemImage: "chevron.left", label: "Close") { close() }
                .keyboardShortcut(.escape, modifiers: [])
            Text(item.displayTitle)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
            Spacer()
            ToolButton(systemImage: "pencil.tip.crop.circle", label: showsTools ? "Hide drawing tools" : "Show drawing tools",
                       isActive: showsTools, activeStyle: .tinted) { withAnimation(.snappy(duration: 0.2)) { showsTools.toggle() } }
                .keyboardShortcut("d", modifiers: [])
            ToolButton(systemImage: "ruler", label: showsScrubber ? "Hide frame scrubber" : "Show frame scrubber",
                       isActive: showsScrubber, activeStyle: .tinted) { showsScrubber.toggle() }
                .keyboardShortcut("s", modifiers: [])
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(height: Theme.Size.barHeight)
        .background(Theme.Palette.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.separator).frame(height: 1) }
    }

    private var stage: some View {
        GeometryReader { geo in
            let rect = VideoFit.rect(for: controller.naturalSize, in: geo.size)
            ZStack(alignment: .topLeading) {
                Theme.Palette.stage
                if controller.isReady {
                    PlayerSurface(player: controller.player)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                    if showsTools {
                        AnnotationOverlay(
                            store: store,
                            tools: tools,
                            videoSize: controller.naturalSize,
                            currentTime: { controller.currentTime },
                            onInteractionBegan: { controller.pause() }
                        )
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                    } else {
                        // Drawings stay visible while the tools are hidden.
                        Canvas { context, size in
                            context.withCGContext { ctx in
                                AnnotationRenderer.draw(store.annotations, in: ctx, space: VideoSpace(size: size))
                            }
                        }
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                        .contentShape(Rectangle())
                        .onTapGesture { controller.togglePlay() }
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
        }
        .clipped()
    }

    private func load() async {
        store = AnnotationStore(annotations: AnnotationCoding.decode(item.annotationsData))
        store.onChange = { [item, context] annotations in
            item.annotationsData = AnnotationCoding.encode(annotations)
            try? context.save()
        }
        guard let url = item.mediaURL else { return }
        await controller.load(url: url, window: item.playWindow)
    }

    private func close() {
        controller.tearDown()
        item.workspaceDidClose()
        onClose()
    }
}
