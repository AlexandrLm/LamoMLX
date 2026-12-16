import SwiftUI

/// Ends text editing from the keyboard accessory bar on iOS. No-op on macOS.
private struct KeyboardDoneToolbar: ViewModifier {
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
            content.toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()

                    Button(String(localized: "Готово")) {
                        dismiss()
                    }
                    .font(.system(.footnote, weight: .medium))
                }
            }
        #else
            content
        #endif
    }
}

extension View {
    /// Adds the shared "Готово" keyboard toolbar button for `isFocused`.
    func keyboardDoneToolbar(isFocused: FocusState<Bool>.Binding) -> some View {
        keyboardDoneToolbar { isFocused.wrappedValue = false }
    }

    /// Adds the shared "Готово" keyboard toolbar button for screens that
    /// track focus with their own field state.
    func keyboardDoneToolbar(dismiss: @escaping () -> Void) -> some View {
        modifier(KeyboardDoneToolbar(dismiss: dismiss))
    }
}
