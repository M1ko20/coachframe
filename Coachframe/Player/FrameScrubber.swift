import SwiftUI
import UIKit

/// A ruler with one tick per frame under the video. Drag sideways to move
/// frame by frame (a flick keeps it turning), tap left or right of the centre
/// line to step one frame. No thumbnails: decoding frames during playback
/// makes fast playback stutter on slower iPads.
struct FrameScrubber: UIViewRepresentable {
    let controller: PlayerController

    func makeUIView(context: Context) -> FrameScrubberView {
        let view = FrameScrubberView()
        view.attach(controller)
        return view
    }

    func updateUIView(_ view: FrameScrubberView, context: Context) {
        view.attach(controller)
    }
}

final class FrameScrubberView: UIView {
    /// Points between two frame ticks.
    static let tickSpacing: CGFloat = 14

    private weak var controller: PlayerController?
    private var subscription: TimeSubscription?
    private var shownFrame = -1

    /// Fractional frame position while dragging or coasting.
    private var dragFrame: Double = 0
    private var lastTranslation: CGFloat = 0
    private var velocity: Double = 0 // frames per second
    private var coastLink: CADisplayLink?
    private var lastCoastTimestamp: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentMode = .redraw
        isOpaque = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = String(localized: "Frame scrubber")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func attach(_ controller: PlayerController) {
        guard self.controller !== controller else { return }
        self.controller = controller
        subscription = controller.subscribeTime { [weak self] time in
            guard let self, let controller = self.controller else { return }
            let frame = FrameMath.frameIndex(at: time, fps: controller.fps)
            if frame != self.shownFrame, self.coastLink == nil {
                self.shownFrame = frame
                self.dragFrame = Double(frame)
                self.setNeedsDisplay()
            }
        }
    }

    private var maxFrame: Double {
        guard let controller else { return 0 }
        return Double(max(0, FrameMath.frameIndex(at: controller.duration, fps: controller.fps) - 1))
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let spacing = Self.tickSpacing
        let midX = bounds.midX
        let position = dragFrame
        let fraction = position - position.rounded(.down)
        let base = Int(position.rounded(.down))
        let visible = Int(bounds.width / spacing / 2) + 2
        let fps = Int((controller?.fps ?? 30).rounded())

        for offset in -visible...visible {
            let frame = base + offset
            guard frame >= 0, Double(frame) <= maxFrame else { continue }
            let x = midX + (CGFloat(offset) - CGFloat(fraction)) * spacing
            let isSecond = fps > 0 && frame % fps == 0
            let height: CGFloat = isSecond ? bounds.height * 0.55 : bounds.height * 0.3
            let alpha = 1 - min(abs(x - midX) / (bounds.width / 2), 1) * 0.75
            ctx.setFillColor(UIColor.white.withAlphaComponent((isSecond ? 0.7 : 0.35) * alpha).cgColor)
            ctx.fill(CGRect(x: x - 0.5, y: bounds.midY - height / 2, width: 1, height: height))
        }
        ctx.setFillColor(UIColor.coachframeAccent.cgColor)
        ctx.fill(CGRect(x: midX - 1, y: 2, width: 2, height: bounds.height - 4))
    }

    private func show(frame: Double) {
        dragFrame = min(max(frame, 0), maxFrame)
        let whole = Int(dragFrame.rounded())
        if whole != shownFrame, let controller {
            shownFrame = whole
            controller.seek(to: FrameMath.seekTime(forFrame: whole, fps: controller.fps))
        }
        setNeedsDisplay()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let controller else { return }
        let translation = gesture.translation(in: self).x
        switch gesture.state {
        case .began:
            stopCoasting()
            controller.pause()
            dragFrame = Double(controller.currentFrame)
            lastTranslation = translation
        case .changed:
            // Dragging the ruler left moves forward, like turning a jog wheel.
            let delta = Double(-(translation - lastTranslation) / Self.tickSpacing)
            lastTranslation = translation
            show(frame: dragFrame + delta)
        case .ended:
            velocity = Double(-gesture.velocity(in: self).x / Self.tickSpacing)
            if abs(velocity) > 8 { startCoasting() }
        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        stopCoasting()
        let x = gesture.location(in: self).x
        controller?.step(frames: x < bounds.midX ? -1 : 1)
    }

    private func startCoasting() {
        lastCoastTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(coast(_:)))
        link.add(to: .main, forMode: .common)
        coastLink = link
    }

    private func stopCoasting() {
        coastLink?.invalidate()
        coastLink = nil
    }

    @objc private func coast(_ link: CADisplayLink) {
        if lastCoastTimestamp == 0 {
            lastCoastTimestamp = link.timestamp
            return
        }
        let dt = link.timestamp - lastCoastTimestamp
        lastCoastTimestamp = link.timestamp
        velocity *= pow(0.04, dt) // strong friction: a flick lasts about a second
        show(frame: dragFrame + velocity * dt)
        if abs(velocity) < 2 || dragFrame <= 0 || dragFrame >= maxFrame { stopCoasting() }
    }

    override func accessibilityIncrement() { controller?.step(frames: 1) }
    override func accessibilityDecrement() { controller?.step(frames: -1) }
}
