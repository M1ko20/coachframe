import SwiftUI

/// Vertical rail beside the video: tools, style, undo/redo, delete.
struct ToolRail: View {
    let store: AnnotationStore
    @Bindable var tools: ToolState
    var available: [Tool] = Tool.videoTools

    @State private var showsStyle = false

    var body: some View {
        // A short stage (iPhone in landscape) scrolls the rail instead of clipping it.
        ViewThatFits(in: .vertical) {
            column(fill: true)
            ScrollView(.vertical, showsIndicators: false) { column(fill: false) }
        }
        .frame(width: Theme.Size.touch + Theme.Space.s * 2)
        .background(Theme.Palette.chrome)
    }

    private func column(fill: Bool) -> some View {
        VStack(spacing: Theme.Space.xs) {
            ForEach(available, id: \.self) { tool in
                ToolButton(systemImage: tool.systemImage, label: tool.label, isActive: tools.tool == tool) {
                    tools.tool = tool
                    if tool != .select { store.selectedID = nil }
                }
                .overlay(alignment: .bottomTrailing) {
                    if tool != .select {
                        Circle()
                            .fill(Color(cgColor: tools.style(for: tool).color.cgColor))
                            .frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Theme.Palette.chrome, lineWidth: 1.5))
                            .offset(x: -5, y: -5)
                            .allowsHitTesting(false)
                    }
                }
                .keyboardShortcut(tool.shortcut, modifiers: [])
            }

            Rectangle().fill(Theme.Palette.separator).frame(width: 24, height: 1).padding(.vertical, Theme.Space.xs)

            Button { showsStyle.toggle() } label: {
                StyleSwatch(style: editedStyle)
                    .frame(width: Theme.Size.touch, height: Theme.Size.touch)
            }
            .accessibilityLabel(Text("Colour and line"))
            .popover(isPresented: $showsStyle, arrowEdge: .leading) {
                StylePicker(style: Binding(get: { editedStyle }, set: { setEditedStyle($0) }), showsDash: editedTool.hasDash)
                    .presentationCompactAdaptation(.popover)
            }

            ToolButton(systemImage: Tool.eraser.systemImage, label: Tool.eraser.label, isActive: tools.tool == .eraser) {
                tools.tool = .eraser
                store.selectedID = nil
            }
            .keyboardShortcut(Tool.eraser.shortcut, modifiers: [])

            if fill { Spacer(minLength: Theme.Space.s) }

            ToolButton(systemImage: "arrow.uturn.backward", label: "Undo") { store.undo() }
                .disabled(!store.canUndo)
                .keyboardShortcut("z", modifiers: .command)
            ToolButton(systemImage: "arrow.uturn.forward", label: "Redo") { store.redo() }
                .disabled(!store.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            if let selected = store.selectedID {
                ToolButton(systemImage: "trash", label: "Delete drawing") { store.remove(id: selected) }
                    .keyboardShortcut(.delete, modifiers: [])
            } else {
                ToolButton(systemImage: "xmark.bin", label: "Clear all drawings") { store.clear() }
                    .disabled(store.annotations.isEmpty)
            }
        }
        .padding(.vertical, Theme.Space.s)
        .padding(.horizontal, Theme.Space.xs)
    }

    /// With the select tool and a selection, the style controls edit that drawing.
    private var editedTool: Tool {
        if tools.tool == .select, let selected = store.selected { return selected.tool }
        return tools.tool == .select || tools.tool == .eraser ? .pen : tools.tool
    }

    private var editedStyle: AnnotationStyle {
        if tools.tool == .select, let selected = store.selected { return selected.style }
        return tools.style(for: editedTool)
    }

    private func setEditedStyle(_ style: AnnotationStyle) {
        if tools.tool == .select, var selected = store.selected {
            selected.style = style
            if case .text(let origin, let string, _) = selected.shape {
                selected.shape = .text(origin: origin, string: string, fontSize: textSize(forWidth: style.width))
            } else if case .player(let center, let label, _) = selected.shape {
                selected.shape = .player(center: center, label: label, radius: tokenRadius(forWidth: style.width))
            } else if case .ball(let center, _) = selected.shape {
                selected.shape = .ball(center: center, radius: ballRadius(forWidth: style.width))
            }
            store.replace(selected)
        } else {
            tools.setStyle(style, for: editedTool)
        }
    }
}

private struct StyleSwatch: View {
    let style: AnnotationStyle

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(Theme.Palette.control)
            Capsule()
                .fill(Color(cgColor: style.color.cgColor))
                .frame(width: 22, height: max(3, style.width / 1.6))
        }
    }
}

/// Colour, thickness and dash for the active tool or the selected drawing.
struct StylePicker: View {
    @Binding var style: AnnotationStyle
    var showsDash: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            section("Colour") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Theme.Size.touch), spacing: Theme.Space.xs), count: 4),
                          spacing: Theme.Space.xs) {
                    ForEach(AnnotationColor.allCases, id: \.self) { color in
                        Button { style.color = color } label: {
                            Circle()
                                .fill(Color(cgColor: color.cgColor))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                                .padding(4)
                                .overlay(Circle().stroke(style.color == color ? Theme.Palette.accent : .clear, lineWidth: 2))
                                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                        }
                        .accessibilityLabel(Text(color.label))
                    }
                }
            }
            section("Thickness") {
                HStack(spacing: Theme.Space.xs) {
                    ForEach(AnnotationStyle.widths, id: \.self) { width in
                        optionButton(isOn: style.width == width) {
                            Capsule().frame(width: 24, height: max(2, width / 1.6))
                        } action: { style.width = width }
                    }
                }
            }
            if showsDash {
                section("Line") {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(StrokeDash.allCases, id: \.self) { dash in
                            optionButton(isOn: style.dash == dash) {
                                DashSample(dash: dash).frame(width: 28, height: 4)
                            } action: { style.dash = dash }
                        }
                    }
                }
            }
        }
        .padding(Theme.Space.l)
        .frame(width: 4 * Theme.Size.touch + 3 * Theme.Space.xs + Theme.Space.l * 2)
        .background(Theme.Palette.chrome)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title).font(Theme.Font.caption).foregroundStyle(Theme.Palette.textSecondary)
            content()
        }
    }

    private func optionButton<Label: View>(isOn: Bool, @ViewBuilder label: () -> Label, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(isOn ? Theme.Palette.onAccent : Theme.Palette.textPrimary)
                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .fill(isOn ? Theme.Palette.accent : Theme.Palette.control)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct DashSample: View {
    let dash: StrokeDash

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 2, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width - 2, y: size.height / 2))
            let pattern: [CGFloat] = switch dash {
            case .solid: []
            case .dashed: [7, 4]
            case .dotted: [0, 6]
            }
            context.stroke(path, with: .foreground,
                           style: StrokeStyle(lineWidth: 3, lineCap: dash == .dashed ? .butt : .round, dash: pattern))
        }
    }
}

extension Tool {
    var label: LocalizedStringKey {
        switch self {
        case .select: "Select"
        case .pen: "Freehand"
        case .line: "Line"
        case .arrow: "Arrow"
        case .circle: "Circle"
        case .rect: "Rectangle"
        case .text: "Text"
        case .player: "Player"
        case .ball: "Ball"
        case .spotlight: "Spotlight"
        case .eraser: "Eraser"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .select: "v"
        case .pen: "p"
        case .line: "n"
        case .arrow: "a"
        case .circle: "c"
        case .rect: "r"
        case .text: "t"
        case .player: "h"
        case .ball: "b"
        case .spotlight: "o"
        case .eraser: "e"
        }
    }
}

extension AnnotationColor {

    var label: LocalizedStringKey {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .cyan: "Cyan"
        case .blue: "Blue"
        case .white: "White"
        case .black: "Black"
        }
    }
}

extension Annotation {
    var tool: Tool {
        switch shape {
        case .path: .pen
        case .line: .line
        case .arrow: .arrow
        case .rect: .rect
        case .circle: .circle
        case .text: .text
        case .player: .player
        case .ball: .ball
        case .spotlight: .spotlight
        }
    }
}
