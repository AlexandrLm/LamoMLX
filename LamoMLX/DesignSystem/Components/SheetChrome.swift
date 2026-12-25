import SwiftUI

extension View {
    /// Large single-detent sheet chrome shared by settings, metrics and
    /// project sheets. macOS sheets keep their platform default.
    @ViewBuilder
    func largeSheetChrome() -> some View {
        #if os(iOS)
            self
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(LAMColor.background)
        #elseif os(macOS)
            self
                .frame(minWidth: 500, idealWidth: 560, minHeight: 540, idealHeight: 680)
                .background(LAMColor.background)
        #else
            self
        #endif
    }
}

#if os(iOS)
    extension View {
        /// A bottom sheet exactly as tall as its content. When the content does
        /// not fit, as at the largest text sizes, it scrolls.
        func contentSheetChrome() -> some View {
            modifier(ContentSheetChrome())
        }
    }

    private struct ContentSheetChrome: ViewModifier {
        @State private var height: CGFloat = 320

        func body(content: Content) -> some View {
            ScrollView {
                content.onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height = $0 }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
        }
    }
#endif
