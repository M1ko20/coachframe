import SwiftUI
import UIKit

/// The seek bar: drag or tap anywhere to move the playhead. Markers (times in
/// seconds) are drawn as ticks above the track.
struct PlaybackTimeline: UIViewRepresentable {
    let controller: PlayerController
    var markers: [Double] = []
    var loopRange: ClosedRange<Double>?

    func makeUIView(context: Context) -> TimelineUIView {
        let view = TimelineUIView()
        view.attach(controller)
        return view
    }

    func updateUIView(_ view: TimelineUIView, context: Context) {
        view.attach(controller)
        view.markers = markers
        view.loopRange = loopRange
    }
}

final class TimelineUIView: UIView {
    var markers: [Double] = [] { didSet { if markers != oldValue { setNeedsLayout() } } }
    var loopRange: ClosedRange<Double>? { didSet { if loopRange != oldValue { setNeedsLayout() } } }

    private weak var controller: PlayerController?
    private var subscription: TimeSubscription?
    private var time: Double = 0
    private var wasPlaying = false

    private let track = CALayer()
    private let progress = CALayer()
    private let loopLayer = CALayer()
    private let markerLayer = CAShapeLayer()
    private let playhead = CALayer()

    private let trackHeight: CGFloat = 4
    private let inset: CGFloat = 10

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        track.backgroundColor = UIColor.white.withAlphaComponent(0.14).cgColor
        track.cornerRadius = trackHeight / 2
        progress.backgroundColor = UIColor.white.withAlphaComponent(0.55).cgColor
        progress.cornerRadius = trackHeight / 2
        loopLayer.backgroundColor = UIColor.coachframeAccent.withAlphaComponent(0.35).cgColor
        markerLayer.fillColor = UIColor.coachframeAccent.cgColor
        playhead.backgroundColor = UIColor.coachframeAccent.cgColor
        playhead.cornerRadius = 1.5
        [track, loopLayer, progress, markerLayer, playhead].forEach(layer.addSublayer)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func attach(_ controller: PlayerController) {
        guard self.controller !== controller else { return }
        self.controller = controller
        subscription = controller.subscribeTime { [weak self] time in
            self?.time = time
            self?.updatePlayhead()
        }
    }

    private var duration: Double { max(controller?.duration ?? 0, 0.001) }
    private var usableWidth: CGFloat { max(bounds.width - inset * 2, 1) }

    private func x(for seconds: Double) -> CGFloat {
        inset + usableWidth * CGFloat(min(max(seconds / duration, 0), 1))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let midY = bounds.midY
        track.frame = CGRect(x: inset, y: midY - trackHeight / 2, width: usableWidth, height: trackHeight)
        if let loopRange {
            let start = x(for: loopRange.lowerBound), end = x(for: loopRange.upperBound)
            loopLayer.isHidden = false
            loopLayer.frame = CGRect(x: start, y: midY - 8, width: max(end - start, 2), height: 16)
        } else {
            loopLayer.isHidden = true
        }
        let path = UIBezierPath()
        for marker in markers {
            path.append(UIBezierPath(rect: CGRect(x: x(for: marker) - 1, y: midY - 12, width: 2, height: 6)))
        }
        markerLayer.path = path.cgPath
        CATransaction.commit()
        updatePlayhead()
    }

    private func updatePlayhead() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let px = x(for: time)
        progress.frame = CGRect(x: inset, y: bounds.midY - trackHeight / 2, width: px - inset, height: trackHeight)
        playhead.frame = CGRect(x: px - 1.5, y: bounds.midY - 11, width: 3, height: 22)
        CATransaction.commit()
        accessibilityValue = FrameMath.timecode(time)
    }

    private func seconds(at point: CGPoint) -> Double {
        Double((point.x - inset) / usableWidth) * duration
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let controller else { return }
        switch gesture.state {
        case .began:
            wasPlaying = controller.isPlaying
            controller.pause()
            controller.seek(to: seconds(at: gesture.location(in: self)))
        case .changed:
            controller.seek(to: seconds(at: gesture.location(in: self)))
        case .ended, .cancelled:
            if wasPlaying { controller.play() }
        default: break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        controller?.seek(to: seconds(at: gesture.location(in: self)))
    }

    override func accessibilityIncrement() { controller?.seek(by: 5) }
    override func accessibilityDecrement() { controller?.seek(by: -5) }
}
