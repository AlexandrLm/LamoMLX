import SwiftUI

extension View {
    /// Selection is costly on views that change on every token, so it is only
    /// enabled once a message has finished streaming.
    @ViewBuilder
    func selectableText(_ isSelectable: Bool) -> some View {
        if isSelectable {
            textSelection(.enabled)
        } else {
            textSelection(.disabled)
        }
    }
}
