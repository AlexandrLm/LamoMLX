import SwiftUI

/// Token budget that can be typed directly or stepped. Minus and plus halve
/// and double it — token budgets live on powers of two, and a linear step
/// would take hundreds of taps to cross a large window. The field keeps its
/// own text so a partly typed number never reaches the binding; commit clamps
/// it to the current window.
struct GenerationTokenField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        GenerationStepper(
            canDecrease: value > range.lowerBound,
            canIncrease: value < range.upperBound,
            decrease: { set(value / 2) },
            increase: { set(value * 2) }
        ) {
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(width: 76)
                .padding(.vertical, 3)
                .overlay(alignment: .bottom) {
                    // The underline only appears while typing, so the row
                    // stays as quiet as its neighbours at rest.
                    Rectangle()
                        .fill(LAMColor.accent)
                        .frame(height: 1)
                        .opacity(isFocused ? 1 : 0)
                }
                .focused($isFocused)
                #if os(iOS)
                    .keyboardType(.numberPad)
                #endif
                .onSubmit { commit() }
                .onChange(of: isFocused) { _, focused in
                    if !focused { commit() }
                }
                .onChange(of: value) { _, newValue in
                    text = newValue.formatted()
                }
                .onAppear { text = value.formatted() }
                .accessibilityLabel(String(localized: "Максимум ответа, токенов"))
        }
        .sensoryFeedback(.selection, trigger: value)
        .keyboardDoneToolbar(isFocused: $isFocused)
    }

    private func set(_ newValue: Int) {
        value = min(max(newValue, range.lowerBound), range.upperBound)
        text = value.formatted()
    }

    private func commit() {
        guard let parsed = Int(text.filter(\.isNumber)) else {
            text = value.formatted()
            return
        }
        set(parsed)
    }
}
