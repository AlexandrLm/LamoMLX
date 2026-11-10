import SwiftUI

/// Gives a compact icon control the 44 pt minimum hit area required on iOS
/// without changing how the glyph itself is drawn. Layout does grow to the
/// minimum, which is intended: rows already reserve that height.
private struct IconHitTarget: ViewModifier {
    let side: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .frame(minWidth: side, minHeight: side)
                .contentShape(Rectangle())
        #else
            content
        #endif
    }
}

extension View {
    /// Expands a small icon control to the platform's minimum tappable size.
    func iconHitTarget(_ side: CGFloat = 44) -> some View {
        modifier(IconHitTarget(side: side))
    }
}

/// Icon-only button: the hit target, the VoiceOver label, the tooltip and the
/// press feedback live here, so a call site cannot forget one of them.
struct LAMIconButton<Icon: View>: View {
    let label: String
    var help: String?
    var role: ButtonRole?
    var isEnabled: Bool
    var pressScale: CGFloat
    var pressOpacity: Double
    let action: () -> Void
    private let icon: Icon

    init(
        label: String,
        help: String? = nil,
        role: ButtonRole? = nil,
        isEnabled: Bool = true,
        pressScale: CGFloat = 1,
        pressOpacity: Double = 1,
        action: @escaping () -> Void,
        @ViewBuilder icon: () -> Icon
    ) {
        self.label = label
        self.help = help
        self.role = role
        self.isEnabled = isEnabled
        self.pressScale = pressScale
        self.pressOpacity = pressOpacity
        self.action = action
        self.icon = icon()
    }

    var body: some View {
        Button(role: role, action: action) {
            icon.iconHitTarget()
        }
        .buttonStyle(
            LAMPressableStyle(scale: pressScale, pressedOpacity: pressOpacity)
        )
        .disabled(!isEnabled)
        .help(help ?? label)
        .accessibilityLabel(label)
    }
}
