import SwiftUI

// MARK: - Liquid Glass / chrome helpers

extension View {
    /// Liquid Glass на iOS 26 / macOS 26, материал на старых системах.
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(LAMColor.surface.opacity(0.88))
                    shape.stroke(LAMColor.border, lineWidth: 0.75)
                }
            }
            .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 3)
        }
    }

    /// На iOS 26+ панель инструментов остаётся прозрачной со стеклом и мягким
    /// затуханием списка под ней; сплошной фон нужен только старым системам.
    @ViewBuilder
    func chatChromeBackground() -> some View {
        #if os(iOS)
            if #available(iOS 26.0, *) {
                self
            } else {
                toolbarBackground(LAMColor.background, for: .navigationBar)
            }
        #elseif os(macOS)
            if #available(macOS 26.0, *) {
                self
            } else {
                toolbarBackground(LAMColor.background, for: .windowToolbar)
            }
        #else
            self
        #endif
    }

    /// Мягкое затухание контента у верхнего и нижнего краёв (iOS 26+).
    @ViewBuilder
    func softScrollEdges() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
}
