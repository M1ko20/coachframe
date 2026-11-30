import SwiftUI

/// In and out points of a clip being trimmed, relative to the loaded window.
nonisolated struct TrimSelection: Equatable {
    /// The part of the match file that is loaded while trimming.
    var window: ClosedRange<Double>
    var inPoint: Double
    var outPoint: Double

    static let minimumLength = 0.5
    /// How far the clip can grow on each side in one trim.
    static let margin = 15.0

    var length: Double { outPoint - inPoint }
    var fileRange: ClosedRange<Double> { (window.lowerBound + inPoint)...(window.lowerBound + outPoint) }

    /// Window around `clip` (file seconds) inside a file of `duration`.
    init(clip: ClosedRange<Double>, fileDuration duration: Double) {
        let lower = max(0, clip.lowerBound - Self.margin)
        let upper = max(clip.upperBound, min(duration, clip.upperBound + Self.margin))
        window = lower...upper
        inPoint = clip.lowerBound - lower
        outPoint = clip.upperBound - lower
    }

    mutating func setIn(_ time: Double) {
        inPoint = min(max(0, time), outPoint - Self.minimumLength)
    }

    mutating func setOut(_ time: Double) {
        outPoint = max(min(window.upperBound - window.lowerBound, time), inPoint + Self.minimumLength)
    }
}

/// Two handles over a track: drag to set where the clip starts and ends.
struct TrimBar: View {
    @Binding var selection: TrimSelection
    /// Called while a handle moves, with the time to show.
    let onScrub: (Double) -> Void
    let onCancel: () -> Void
    let onDone: () -> Void

    private var total: Double { selection.window.upperBound - selection.window.lowerBound }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "scissors")
                .foregroundStyle(Theme.Palette.accent)
                .accessibilityHidden(true)
            GeometryReader { geo in
                let width = geo.size.width
                let x = { (t: Double) in total > 0 ? CGFloat(t / total) * width : 0 }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(height: 6)
                    Rectangle()
                        .fill(Theme.Palette.accent.opacity(0.3))
                        .frame(width: max(0, x(selection.outPoint) - x(selection.inPoint)), height: 28)
                        .offset(x: x(selection.inPoint))
                    handle(at: x(selection.inPoint), width: width, label: "Clip start") { time in
                        selection.setIn(time)
                        onScrub(selection.inPoint)
                    }
                    handle(at: x(selection.outPoint), width: width, label: "Clip end") { time in
                        selection.setOut(time)
                        onScrub(selection.outPoint)
                    }
                }
                .frame(maxHeight: .infinity)
                .coordinateSpace(.named("trimTrack"))
            }
            Text(FrameMath.timecode(selection.length))
                .font(Theme.Font.timecode)
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(minWidth: 64, alignment: .trailing)
            Button("Cancel", action: onCancel)
                .font(Theme.Font.label)
                .frame(minHeight: Theme.Size.touch)
            Button("Done", action: onDone)
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(height: Theme.Size.barHeight)
    }

    private func handle(at position: CGFloat, width: CGFloat, label: LocalizedStringKey,
                        move: @escaping (Double) -> Void) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Theme.Palette.accent)
            .frame(width: 6, height: 34)
            .frame(width: Theme.Size.touch, height: Theme.Size.touch)
            .contentShape(Rectangle())
            .offset(x: position - Theme.Size.touch / 2)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("trimTrack"))
                    .onChanged { value in move(Double(value.location.x / max(width, 1)) * total) }
            )
            .accessibilityLabel(Text(label))
    }
}
