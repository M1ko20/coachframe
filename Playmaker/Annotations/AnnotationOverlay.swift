import SwiftUI

/// The drawing layer. Placed exactly over the video rect; draws committed
/// annotations plus the one gesture in progress, and turns touches into
/// annotations for the active tool.
struct AnnotationOverlay: View {
    let store: AnnotationStore
    let tools: ToolState
    /// Size of the video in pixels (for the aspect ratio of circles).
    let videoSize: CGSize
    let currentTime: () -> Double
    var onInteractionBegan: () -> Void = {}

    @State private var draft: Annotation?
    @State private var gestureStart: CGPoint?
    @State private var freehand: [CGPoint] = []
    @State private var moving: Annotation?
    @State private var textPrompt: TextPrompt?

    private struct TextPrompt: Identifiable {
        let id = UUID()
        var origin: CGPoint
        var editing: Annotation?
        var text: String
    }

    var body: some View {
        GeometryReader { geo in
            let space = VideoSpace(size: geo.size)
            Canvas { context, _ in
                context.withCGContext { ctx in
                    let shown = store.annotations.map { $0.id == draft?.id ? draft! : $0 }
                    AnnotationRenderer.draw(shown, in: ctx, space: space, selected: store.selectedID)
                    if let draft, !store.annotations.contains(where: { $0.id == draft.id }) {
                        AnnotationRenderer.draw(draft, in: ctx, space: space)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(drawGesture(space: space))
            .simultaneousGesture(
                SpatialTapGesture(count: 2).onEnded { value in editText(at: value.location, space: space) },
                // Only where a double tap cannot also be two dots of a drawing.
                including: tools.tool == .select || tools.tool == .text ? .all : .subviews
            )
        }
        .alert(textPrompt?.editing == nil ? "Add text" : "Edit text",
               isPresented: Binding(get: { textPrompt != nil }, set: { if !$0 { textPrompt = nil } })) {
            TextField("Text", text: Binding(get: { textPrompt?.text ?? "" }, set: { textPrompt?.text = $0 }))
            Button("Cancel", role: .cancel) { textPrompt = nil }
            Button("Done") { commitText() }
        }
    }

    // MARK: Gestures

    private func drawGesture(space: VideoSpace) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if gestureStart == nil { begin(at: value.startLocation, space: space) }
                update(to: value.location, space: space)
            }
            .onEnded { value in
                end(at: value.location, space: space)
            }
    }

    private func begin(at point: CGPoint, space: VideoSpace) {
        gestureStart = point
        onInteractionBegan()
        let tool = tools.tool
        switch tool {
        case .select:
            let hit = store.annotations.last { AnnotationGeometry.hitTest($0, at: point, in: space) }
            store.selectedID = hit?.id
            moving = hit
        case .pen:
            freehand = [point]
            draft = Annotation(shape: .path([space.toVideo(point)]), style: tools.currentStyle,
                               anchorTime: currentTime())
        case .text:
            break
        default:
            draft = nil
        }
    }

    private func update(to point: CGPoint, space: VideoSpace) {
        guard let start = gestureStart else { return }
        let a = space.toVideo(start), b = space.toVideo(point)
        let style = tools.currentStyle
        switch tools.tool {
        case .select:
            guard let moving else { return }
            let offset = CGVector(dx: b.x - a.x, dy: b.y - a.y)
            var moved = moving
            moved.shape = AnnotationGeometry.translated(moving.shape, by: offset)
            draft = moved
        case .pen:
            freehand.append(point)
            let simplified = AnnotationGeometry.simplify(freehand, minDistance: 2)
            draft?.shape = .path(simplified.map(space.toVideo))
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
        case .text:
            break
        }
    }

    private func shapeDraft(_ shape: AnnotationShape, _ style: AnnotationStyle) -> Annotation {
        var annotation = draft ?? Annotation(shape: shape, style: style, anchorTime: currentTime())
        annotation.shape = shape
        return annotation
    }

    private func end(at point: CGPoint, space: VideoSpace) {
        defer {
            gestureStart = nil
            draft = nil
            moving = nil
            freehand = []
        }
        guard let start = gestureStart else { return }
        let travelled = hypot(point.x - start.x, point.y - start.y)

        switch tools.tool {
        case .select:
            if let draft, travelled > 2 { store.replace(draft) }
        case .text:
            if travelled < 10 {
                textPrompt = TextPrompt(origin: space.toVideo(point), editing: nil, text: "")
            }
        case .pen:
            if let draft { store.add(draft) }
        default:
            // A tap with a shape tool would leave an invisible shape; ignore it.
            if let draft, travelled > 6 { store.add(draft) }
        }
    }

    private func editText(at point: CGPoint, space: VideoSpace) {
        guard let hit = store.annotations.last(where: {
            if case .text = $0.shape { return AnnotationGeometry.hitTest($0, at: point, in: space) }
            return false
        }), case .text(let origin, let string, _) = hit.shape else { return }
        store.selectedID = hit.id
        textPrompt = TextPrompt(origin: origin, editing: hit, text: string)
    }

    private func commitText() {
        guard let prompt = textPrompt else { return }
        textPrompt = nil
        let text = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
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
