import CoreGraphics
import Foundation
import Observation

/// Turns one-finger or Pencil input into annotations for the active tool.
///
/// The gesture in progress (`draft`) lives here, outside the store, and is
/// committed to the store once, when the touch ends. Points are in the
/// coordinates of the video rect on screen (see `VideoSpace`).
@Observable
final class AnnotationInteraction {
    let store: AnnotationStore
    let tools: ToolState
    /// Size of the video in pixels (aspect ratio for circles).
    var videoSize: CGSize = CGSize(width: 16, height: 9)
    @ObservationIgnored var currentTime: () -> Double = { 0 }
    /// A tap with the spotlight tool, in normalized video coordinates; the owner tracks the player.
    @ObservationIgnored var onSpotlight: ((CGPoint) -> Void)?

    /// The annotation being drawn or moved.
    private(set) var draft: Annotation?
    /// Set when the user should type a text (new or edited).
    var textPrompt: TextPrompt?

    @ObservationIgnored private var gestureStart: CGPoint?
    @ObservationIgnored private var freehand: [CGPoint] = []
    @ObservationIgnored private var moving: Annotation?
    /// A player or ball is being dragged (any tool but the eraser).
    @ObservationIgnored private var draggingToken = false
    /// The touch started on a player or ball (no new one is added there).
    @ObservationIgnored private var startedOnToken = false
    /// Drawings the eraser has touched in this stroke; hidden now, removed when it ends.
    private var erased: Set<UUID> = []

    struct TextPrompt: Identifiable {
        let id = UUID()
        var origin: CGPoint
        var editing: Annotation?
        var text: String
    }

    init(store: AnnotationStore, tools: ToolState) {
        self.store = store
        self.tools = tools
    }

    /// What is on screen right now, including the drawing in progress.
    var visibleAnnotations: [Annotation] {
        var shown = store.annotations
        if !erased.isEmpty { shown.removeAll { erased.contains($0.id) } }
        if let draft {
            if let index = shown.firstIndex(where: { $0.id == draft.id }) {
                shown[index] = draft
            } else {
                shown.append(draft)
            }
        }
        return shown
    }

    // MARK: Touch phases

    /// The topmost player or ball under the point.
    func token(at point: CGPoint, space: VideoSpace) -> Annotation? {
        store.annotations.last { $0.shape.isToken && AnnotationGeometry.hitTest($0, at: point, in: space) }
    }

    /// A touch (finger or Pencil) that starts on a player or ball moves it, whatever the
    /// tool except the eraser: a line can stay selected while the players are moved.
    func begin(at point: CGPoint, space: VideoSpace) {
        gestureStart = point
        let onToken = token(at: point, space: space)
        startedOnToken = onToken != nil
        if tools.tool != .eraser, let onToken {
            draggingToken = true
            moving = onToken
            if [.select, .player, .ball].contains(tools.tool) { store.selectedID = onToken.id }
            return
        }
        switch tools.tool {
        case .select:
            let time = currentTime()
            let hit = store.annotations.last { AnnotationGeometry.hitTest($0, at: point, in: space, time: time) }
            store.selectedID = hit?.id
            moving = hit
        case .player, .ball:
            // A tap on an empty spot adds one (see `end`).
            store.selectedID = onToken?.id
            moving = nil
        case .eraser:
            erase(at: point, space: space)
        case .pen:
            freehand = [point]
            draft = Annotation(shape: .path([space.toVideo(point)]), style: tools.currentStyle, anchorTime: currentTime())
        default:
            draft = nil
        }
    }

    func update(to point: CGPoint, space: VideoSpace) {
        guard let start = gestureStart else { return }
        let a = space.toVideo(start), b = space.toVideo(point)
        let style = tools.currentStyle
        if draggingToken, let moving {
            var moved = moving
            moved.shape = AnnotationGeometry.translated(moving.shape, by: CGVector(dx: b.x - a.x, dy: b.y - a.y))
            draft = moved
            return
        }
        switch tools.tool {
        case .select:
            guard let moving else { return }
            var moved = moving
            moved.shape = AnnotationGeometry.translated(moving.shape, by: CGVector(dx: b.x - a.x, dy: b.y - a.y))
            draft = moved
        case .pen:
            freehand.append(point)
            draft?.shape = .path(AnnotationGeometry.simplify(freehand, minDistance: 2).map(space.toVideo))
        case .line:
            draft = shapeDraft(.line(a, b), style)
        case .arrow:
            draft = shapeDraft(.arrow(a, b), style)
        case .rect:
            draft = shapeDraft(.rect(AnnotationGeometry.rect(from: a, to: b)), style)
        case .circle:
            let aspect = videoSize.height > 0 ? videoSize.width / videoSize.height : 16 / 9
            let radius = AnnotationGeometry.circleRadius(center: a, to: b, aspect: aspect)
            draft = shapeDraft(.circle(center: a, radius: radius), style)
        case .eraser:
            erase(at: point, space: space)
        case .text, .spotlight, .player, .ball:
            break
        }
    }

    /// `tapCount` is 2 for the second tap of a double tap.
    func end(at point: CGPoint, space: VideoSpace, tapCount: Int = 1) {
        defer { reset() }
        guard let start = gestureStart else { return }
        let travelled = hypot(point.x - start.x, point.y - start.y)

        if draggingToken {
            if let draft, travelled > 2 {
                store.replace(draft)
            } else if let moving, tapCount >= 2, case .player(let center, let label, _) = moving.shape {
                textPrompt = TextPrompt(origin: center, editing: moving, text: label)
            }
            return
        }

        switch tools.tool {
        case .select:
            if let draft, travelled > 2 {
                store.replace(draft)
            } else if tapCount >= 2 {
                editText(at: point, space: space)
            }
        case .text:
            guard travelled < 10 else { return }
            // Tapping an existing text edits it; anywhere else adds a new one.
            if !editText(at: point, space: space) {
                textPrompt = TextPrompt(origin: space.toVideo(point), editing: nil, text: "")
            }
        case .pen:
            if let draft { store.add(draft) }
        case .player:
            if !startedOnToken, travelled < 10 {
                let style = tools.style(for: .player)
                let label = nextTokenLabel(in: store.annotations, color: style.color)
                let token = Annotation(shape: .player(center: space.toVideo(point), label: label,
                                                      radius: tokenRadius(forWidth: style.width)),
                                       style: style, anchorTime: currentTime())
                store.add(token)
                store.selectedID = token.id
            }
        case .ball:
            if !startedOnToken, travelled < 10 {
                let style = tools.style(for: .ball)
                let ball = Annotation(shape: .ball(center: space.toVideo(point), radius: ballRadius(forWidth: style.width)),
                                      style: style, anchorTime: currentTime())
                store.add(ball)
                store.selectedID = ball.id
            }
        case .spotlight:
            if travelled < 10 { onSpotlight?(space.toVideo(point)) }
        case .eraser:
            erase(at: point, space: space)
            store.remove(ids: erased)
        default:
            // A tap with a shape tool would leave an invisible shape; ignore it.
            if let draft, travelled > 6 { store.add(draft) }
        }
    }

    /// The touch was taken over by another gesture (pinch, system).
    func cancel() { reset() }

    private func reset() {
        gestureStart = nil
        draft = nil
        moving = nil
        draggingToken = false
        startedOnToken = false
        freehand = []
        erased = []
    }

    private func erase(at point: CGPoint, space: VideoSpace) {
        let time = currentTime()
        for annotation in store.annotations where !erased.contains(annotation.id) {
            if AnnotationGeometry.hitTest(annotation, at: point, in: space, time: time) { erased.insert(annotation.id) }
        }
    }

    private func shapeDraft(_ shape: AnnotationShape, _ style: AnnotationStyle) -> Annotation {
        var annotation = draft ?? Annotation(shape: shape, style: style, anchorTime: currentTime())
        annotation.shape = shape
        return annotation
    }

    // MARK: Text

    @discardableResult
    private func editText(at point: CGPoint, space: VideoSpace) -> Bool {
        guard let hit = store.annotations.last(where: {
            if case .text = $0.shape { return AnnotationGeometry.hitTest($0, at: point, in: space) }
            return false
        }), case .text(let origin, let string, _) = hit.shape else { return false }
        store.selectedID = hit.id
        textPrompt = TextPrompt(origin: origin, editing: hit, text: string)
        return true
    }

    func commitText() {
        guard let prompt = textPrompt else { return }
        textPrompt = nil
        let text = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if var editing = prompt.editing, case .player(let center, _, let radius) = editing.shape {
            editing.shape = .player(center: center, label: String(text.prefix(3)), radius: radius)
            store.replace(editing)
            return
        }
        if var editing = prompt.editing {
            if text.isEmpty {
                store.remove(id: editing.id)
            } else if case .text(let origin, _, let size) = editing.shape {
                editing.shape = .text(origin: origin, string: text, fontSize: size)
                store.replace(editing)
            }
            return
        }
        guard !text.isEmpty else { return }
        let style = tools.style(for: .text)
        store.add(Annotation(
            shape: .text(origin: prompt.origin, string: text, fontSize: textSize(forWidth: style.width)),
            style: style,
            anchorTime: currentTime()
        ))
    }
}
