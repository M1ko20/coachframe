import AVFoundation
import SwiftUI
import UIKit

/// The video picture. Sized by its parent to exactly the video rect, so the
/// annotation overlay placed over the same rect lines up pixel for pixel.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resize
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Aspect-fit placement of a video inside a container.
nonisolated enum VideoFit {
    static func rect(for videoSize: CGSize, in container: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / videoSize.width, container.height / videoSize.height)
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

/// Shows the playhead time; updated directly from the player, not by SwiftUI.
struct TimecodeLabel: UIViewRepresentable {
    let controller: PlayerController
    var showsFrames = true

    func makeUIView(context: Context) -> TimecodeUILabel {
        let label = TimecodeUILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        label.textColor = UIColor(Theme.Palette.textPrimary)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.attach(controller, showsFrames: showsFrames)
        return label
    }

    func updateUIView(_ label: TimecodeUILabel, context: Context) {
        label.attach(controller, showsFrames: showsFrames)
    }
}

final class TimecodeUILabel: UILabel {
    private weak var controller: PlayerController?
    private var subscription: TimeSubscription?
    private var showsFrames = true

    func attach(_ controller: PlayerController, showsFrames: Bool) {
        self.showsFrames = showsFrames
        guard self.controller !== controller else { return }
        self.controller = controller
        subscription = controller.subscribeTime { [weak self] time in
            self?.render(time)
        }
    }

    private func render(_ time: Double) {
        guard let controller else { return }
        let text = FrameMath.timecode(time, fps: controller.fps, withFrames: showsFrames)
            + " / " + FrameMath.timecode(controller.duration)
        if self.text != text { self.text = text }
    }
}
