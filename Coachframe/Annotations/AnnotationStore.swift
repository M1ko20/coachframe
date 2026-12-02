import Foundation
import Observation

/// The only place annotations change. Every change is one undo step and
/// triggers `onChange` (autosave). Gestures in progress live elsewhere and
/// commit here once, when they end.
@Observable
final class AnnotationStore {
    private(set) var annotations: [Annotation]
    var selectedID: UUID?

    @ObservationIgnored private var undoStack: [[Annotation]] = []
    @ObservationIgnored private var redoStack: [[Annotation]] = []
    @ObservationIgnored var onChange: (([Annotation]) -> Void)?

    private(set) var canUndo = false
    private(set) var canRedo = false

    static let historyLimit = 200

    init(annotations: [Annotation] = []) {
        self.annotations = annotations
    }

    /// Replaces everything without history or `onChange` (loading a video).
    func load(_ annotations: [Annotation]) {
        self.annotations = annotations
        selectedID = nil
        undoStack.removeAll()
        redoStack.removeAll()
        canUndo = false
        canRedo = false
    }

    var selected: Annotation? {
        selectedID.flatMap { id in annotations.first { $0.id == id } }
    }

    func add(_ annotation: Annotation) {
        commit { $0.append(annotation) }
    }

    func replace(_ annotation: Annotation) {
        guard let index = annotations.firstIndex(where: { $0.id == annotation.id }),
              annotations[index] != annotation else { return }
        commit { $0[index] = annotation }
    }

    func remove(id: UUID) {
        guard annotations.contains(where: { $0.id == id }) else { return }
        if selectedID == id { selectedID = nil }
        commit { $0.removeAll { $0.id == id } }
    }

    /// Several drawings at once, as one undo step (an eraser stroke).
    func remove(ids: Set<UUID>) {
        guard annotations.contains(where: { ids.contains($0.id) }) else { return }
        if let selectedID, ids.contains(selectedID) { self.selectedID = nil }
        commit { $0.removeAll { ids.contains($0.id) } }
    }

    func clear() {
        guard !annotations.isEmpty else { return }
        selectedID = nil
        commit { $0.removeAll() }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        apply(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        apply(next)
    }

    private func commit(_ change: (inout [Annotation]) -> Void) {
        undoStack.append(annotations)
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
        var next = annotations
        change(&next)
        apply(next)
    }

    private func apply(_ next: [Annotation]) {
        annotations = next
        if let selectedID, !next.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        onChange?(next)
    }
}

/// Which tool is active and the style each tool remembers.
@Observable
final class ToolState {
    var tool: Tool = .pen
    private(set) var styles: [Tool: AnnotationStyle] = [:]

    func style(for tool: Tool) -> AnnotationStyle {
        styles[tool] ?? Tool.defaultStyle(for: tool)
    }

    var currentStyle: AnnotationStyle { style(for: tool) }

    func setStyle(_ style: AnnotationStyle, for tool: Tool) {
        styles[tool] = style
    }
}
