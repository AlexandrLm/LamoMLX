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
