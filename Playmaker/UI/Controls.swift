import SwiftUI

/// A square icon button sized for touch. Shows the accent when `isActive`.
struct ToolButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    var isActive = false
    /// Filled for exclusive choices (tools); toggles in bars only tint the icon.
    var activeStyle: ActiveStyle = .filled
    var size: CGFloat = Theme.Size.touch

    enum ActiveStyle { case filled, tinted }

    private var filled: Bool { isActive && activeStyle == .filled }
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(filled ? Theme.Palette.onAccent : isActive ? Theme.Palette.accent : Theme.Palette.textPrimary)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .fill(filled ? Theme.Palette.accent : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text(label))
        .help(Text(label))
    }
}

/// Darkens the control while pressed; no scaling or glow.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(configuration.isPressed ? Theme.Palette.controlPressed : Color.clear)
            )
    }
}

/// A text button for the primary action of a bar.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.Palette.accent
    var foreground: Color = Theme.Palette.onAccent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.label)
            .padding(.horizontal, Theme.Space.l)
            .frame(minHeight: Theme.Size.touch)
            .foregroundStyle(foreground)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(tint.opacity(configuration.isPressed ? 0.8 : 1))
            )
    }
}

/// Thin vertical divider between groups in a bar.
struct BarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.Palette.separator)
            .frame(width: 1, height: 24)
            .padding(.horizontal, Theme.Space.xs)
    }
}
