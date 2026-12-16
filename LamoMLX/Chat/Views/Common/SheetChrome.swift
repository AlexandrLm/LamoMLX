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
        #else
            self
        #endif
    }
}
