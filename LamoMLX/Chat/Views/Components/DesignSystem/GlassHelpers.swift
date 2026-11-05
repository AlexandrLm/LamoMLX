import SwiftUI

// MARK: - Liquid Glass helpers

@available(iOS 26.0, macOS 26.0, *)
private func lamGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

extension View {
    /// Liquid Glass on iOS/macOS 26, a material surface on older systems.
    @ViewBuilder
    func floatingGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(lamGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint ?? LAMColor.surface.opacity(0.88))
                    shape.stroke(LAMColor.border, lineWidth: 0.75)
                }
            }
            .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 3)
        }
    }

    /// Navigation chrome stays clear for Liquid Glass on 26+; older systems
    /// need an explicit background.
    @ViewBuilder
    func navigationChromeBackground() -> some View {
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

    /// Soft fading at the scroll edges on iOS/macOS 26+.
    @ViewBuilder
    func softScrollEdges(_ edges: Edge.Set = .all) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }

    /// Glass that appears and disappears by flowing out of a neighbouring
    /// glass inside `GlassGroup` (the droplet effect). Older systems get a
    /// plain scale transition.
    @ViewBuilder
    func glassMorph(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffectID(id, in: namespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            transition(.scale(scale: 0.4, anchor: .trailing).combined(with: .opacity))
        }
    }

    /// Stable identity for a glass element inside `GlassGroup`.
    @ViewBuilder
    func glassID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// `GlassEffectContainer` on 26+, a plain container on older systems.
struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}
