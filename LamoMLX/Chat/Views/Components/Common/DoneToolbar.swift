import SwiftUI

/// Confirmation toolbar shared by sheets that close with "Готово".
struct DoneToolbar: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Готово")) {
                    dismiss()
                }
                .font(.system(.footnote, weight: .medium))
                .tint(LAMColor.textPrimary)
            }
        }
    }
}

extension View {
    func doneToolbar() -> some View {
        modifier(DoneToolbar())
    }
}
