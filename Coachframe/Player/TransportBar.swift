import SwiftUI

/// Play/pause, frame and 5 s steps, speed, A–B loop and the timecode.
struct TransportBar: View {
    @Bindable var controller: PlayerController
    /// Narrow screens drop the 5 s jumps and the loop (frame steps and the timeline cover them).
    var isCompact = false

    private static let rates: [Float] = [0.25, 0.5, 1, 1.5, 2]

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if !isCompact {
                ToolButton(systemImage: "gobackward.5", label: "Back 5 seconds") { controller.seek(by: -5) }
                    .keyboardShortcut(.leftArrow, modifiers: .shift)
            }
            RepeatButton(systemImage: "backward.frame", label: "Previous frame") { controller.step(frames: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            ToolButton(
                systemImage: controller.isPlaying ? "pause.fill" : "play.fill",
                label: controller.isPlaying ? "Pause" : "Play",
                size: 52
            ) { controller.togglePlay() }
                .keyboardShortcut(.space, modifiers: [])
            RepeatButton(systemImage: "forward.frame", label: "Next frame") { controller.step(frames: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            if !isCompact {
                ToolButton(systemImage: "goforward.5", label: "Forward 5 seconds") { controller.seek(by: 5) }
                    .keyboardShortcut(.rightArrow, modifiers: .shift)
                BarDivider()
            }

            TimecodeLabel(controller: controller)
                .fixedSize()
                .padding(.horizontal, isCompact ? Theme.Space.xs : Theme.Space.s)

            Spacer(minLength: isCompact ? 0 : Theme.Space.s)

            if !isCompact { loopButton }
            rateMenu
        }
        .padding(.horizontal, isCompact ? Theme.Space.s : Theme.Space.m)
        .frame(height: Theme.Size.barHeight + 8)
    }

    private var loopButton: some View {
        ToolButton(
            systemImage: "repeat",
            label: controller.loopRange == nil ? "Loop from here" : "Stop loop",
            isActive: controller.loopRange != nil,
            activeStyle: .tinted
        ) {
            if controller.loopRange != nil {
                controller.loopRange = nil
            } else {
                // Loop the next 5 seconds from the playhead; a precise A–B editor comes later.
                let start = controller.currentTime
                controller.loopRange = start...min(start + 5, controller.duration)
                controller.play()
            }
        }
        .keyboardShortcut("l", modifiers: [])
    }

    private var rateMenu: some View {
        Menu {
            Picker(selection: Binding(get: { controller.rate }, set: { controller.setRate($0) })) {
                ForEach(Self.rates, id: \.self) { rate in
                    Text(Self.format(rate)).tag(rate)
                }
            } label: {
                Text("Playback speed")
            }
        } label: {
            Text(Self.format(controller.rate))
                .font(Theme.Font.timecode)
                .foregroundStyle(controller.rate == 1 ? Theme.Palette.textPrimary : Theme.Palette.accent)
                .frame(minWidth: 56, minHeight: Theme.Size.touch)
        }
        .accessibilityLabel(Text("Playback speed"))
    }

    private static func format(_ rate: Float) -> String {
        rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted(.number.precision(.fractionLength(0...2))))×"
    }
}

/// A button that repeats its action while held (frame stepping).
struct RepeatButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    @State private var timer: Timer?

    var body: some View {
        ToolButton(systemImage: systemImage, label: label, action: action)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35)
                    .onEnded { _ in startRepeating() }
                    .sequenced(before: DragGesture(minimumDistance: 0).onEnded { _ in stopRepeating() })
            )
            .onDisappear(perform: stopRepeating)
    }

    private func startRepeating() {
        stopRepeating()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 12, repeats: true) { _ in
            MainActor.assumeIsolated { action() }
        }
    }

    private func stopRepeating() {
        timer?.invalidate()
        timer = nil
    }
}
