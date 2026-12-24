import SwiftUI

/// The close affordance used by every sheet: the same icon, tint and hit area
/// as the sidebar. On iOS the tappable frame grows to 44 pt while the glyph
/// keeps its compact visual size.
struct SheetCloseButton: View {
    /// Runs instead of closing, when unsaved work has to be checked first.
    var action: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LAMIconButton(label: String(localized: "Закрыть")) {
            if let action { action() } else { dismiss() }
        } icon: {
            Image(systemName: "xmark")
                .font(LAMFont.icon(.regular, .semibold))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .keyboardShortcut(.cancelAction)
    }
}

/// Adds `SheetCloseButton` to the trailing edge of a modal navigation bar.
struct SheetCloseToolbar: ViewModifier {
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetCloseButton()
            }
        }
    }
}

extension View {
    func sheetCloseToolbar() -> some View {
        modifier(SheetCloseToolbar())
    }
}
