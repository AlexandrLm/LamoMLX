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
import SwiftUI

extension View {
    /// A moving highlight for labels that are actively working.
    @ViewBuilder
    func shimmering(active: Bool) -> some View {
        if active {
            modifier(ShimmerModifier())
        } else {
            self
        }
    }
}

private struct ShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.mask {
                // 30 fps is enough for a slow highlight; 60–120 Hz only burns
                // energy without a visible difference.
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    let phase = (time.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5

                    LinearGradient(
                        colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                        startPoint: UnitPoint(x: phase - 0.35, y: 0.5),
                        endPoint: UnitPoint(x: phase + 0.35, y: 0.5)
                    )
                }
            }
        }
    }
}
