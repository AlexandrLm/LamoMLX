import SwiftUI

/// The close affordance used by every sheet: the same icon, tint and hit area
/// as the sidebar. On iOS the tappable frame grows to 44 pt while the glyph
/// keeps its compact visual size.
struct SheetCloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 30, height: 30)
                #if os(iOS)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                #else
                    .contentShape(Circle())
                #endif
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help(String(localized: "Закрыть"))
        .accessibilityLabel(String(localized: "Закрыть"))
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
