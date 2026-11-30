import SwiftUI
import UIKit

/// Zoom and pan of the stage. The content is scaled around its top-left
/// corner and then moved by `offset`; it always covers the whole stage.
nonisolated struct StageZoom: Equatable {
    var scale: CGFloat = 1
    var offset: CGSize = .zero

    static let maxScale: CGFloat = 6

    var isZoomed: Bool { scale > 1.01 }

    /// Stage point → point in the unzoomed content.
    func toContent(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - offset.width) / scale, y: (p.y - offset.height) / scale)
    }

    /// Scales by `factor` keeping the content under `anchor` in place.
    mutating func zoom(by factor: CGFloat, anchor: CGPoint, in size: CGSize) {
        let fixed = toContent(anchor)
        scale = min(max(scale * factor, 1), Self.maxScale)
        offset = CGSize(width: anchor.x - fixed.x * scale, height: anchor.y - fixed.y * scale)
        clamp(in: size)
    }

    mutating func pan(by delta: CGSize, in size: CGSize) {
        offset.width += delta.width
        offset.height += delta.height
        clamp(in: size)
    }

    private mutating func clamp(in size: CGSize) {
        offset.width = min(0, max(size.width * (1 - scale), offset.width))
        offset.height = min(0, max(size.height * (1 - scale), offset.height))
    }
}

/// One touch on the stage: the first finger or the Pencil.
struct StageTouch {
    enum Phase { case began, moved, ended, cancelled }
    var phase: Phase
    var location: CGPoint
    var isPencil: Bool
    var tapCount: Int
}

/// Transparent input layer over the stage. Reports the first touch (with
/// Pencil coalesced samples), and two-finger pinch and pan. When a pinch or
/// pan takes over, the first touch is cancelled.
struct StageInput: UIViewRepresentable {
    var onTouch: (StageTouch) -> Void
    var onPinch: (_ factor: CGFloat, _ anchor: CGPoint) -> Void
    var onPan: (CGSize) -> Void

    func makeUIView(context: Context) -> StageInputView { StageInputView() }

    func updateUIView(_ view: StageInputView, context: Context) {
        view.onTouch = onTouch
        view.onPinch = onPinch
        view.onPan = onPan
    }
}

final class StageInputView: UIView, UIGestureRecognizerDelegate {
    var onTouch: (StageTouch) -> Void = { _ in }
    var onPinch: (CGFloat, CGPoint) -> Void = { _, _ in }
    var onPan: (CGSize) -> Void = { _ in }

    private weak var tracked: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        let directTouches = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.allowedTouchTypes = directTouches
        pinch.delegate = self
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.minimumNumberOfTouches = 2
        pan.allowedTouchTypes = directTouches
        pan.delegate = self
        addGestureRecognizer(pinch)
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        onPinch(recognizer.scale, recognizer.location(in: self))
        recognizer.scale = 1
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let t = recognizer.translation(in: self)
        onPan(CGSize(width: t.x, height: t.y))
        recognizer.setTranslation(.zero, in: self)
    }

    private func report(_ phase: StageTouch.Phase, _ touch: UITouch) {
        onTouch(StageTouch(phase: phase, location: touch.location(in: self),
                           isPencil: touch.type == .pencil, tapCount: touch.tapCount))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard tracked == nil, let touch = touches.first else { return }
        tracked = touch
        report(.began, touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        for sample in event?.coalescedTouches(for: tracked) ?? [tracked] {
            report(.moved, sample)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        report(.ended, tracked)
        self.tracked = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        report(.cancelled, tracked)
        self.tracked = nil
    }
}

/// Draws the annotations (and the one in progress) over the video rect.
struct AnnotationCanvas: View {
    let interaction: AnnotationInteraction
    var showsSelection = true
    /// Shown instead of the store's drawings (tactics board playback).
    var override: [Annotation]?
    /// See `VideoSpace.labelRotation`.
    var labelRotation: CGFloat = 0

    var body: some View {
        let annotations = override ?? interaction.visibleAnnotations
        Group {
            if annotations.hasSpotlights {
                // Spotlights move with the video: redraw every frame while there are any.
                TimelineView(.animation) { _ in canvas(annotations) }
            } else {
                canvas(annotations)
            }
        }
        .allowsHitTesting(false)
    }

    private func canvas(_ annotations: [Annotation]) -> some View {
        let shown = annotations.frozen(at: interaction.currentTime())
        let selected = showsSelection && override == nil ? interaction.store.selectedID : nil
        return Canvas { context, size in
            context.withCGContext { ctx in
                AnnotationRenderer.draw(shown, in: ctx, space: VideoSpace(size: size, labelRotation: labelRotation),
                                        selected: selected)
            }
        }
    }
}
