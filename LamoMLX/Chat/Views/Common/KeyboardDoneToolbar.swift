import SwiftUI

/// Ends text editing from the keyboard accessory bar on iOS. No-op on macOS.
private struct KeyboardDoneToolbar: ViewModifier {
    let isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        #if os(iOS)
            content.toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()

                    Button(String(localized: "Готово")) {
                        isFocused.wrappedValue = false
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
        modifier(KeyboardDoneToolbar(isFocused: isFocused))
    }
}
