import SwiftUI

/// Token budget that can be typed directly or stepped. The field keeps its own
/// draft text so a partly typed number never reaches the binding; commit
/// clamps it to the current context window.
struct GenerationTokenField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            StepButton(symbol: "minus", enabled: value > range.lowerBound) {
                set(value - step)
            }

            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(minWidth: 64)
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

            StepButton(symbol: "plus", enabled: value < range.upperBound) {
                set(value + step)
            }
        }
        .padding(.horizontal, 2)
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                isFocused ? LAMColor.borderStrong : LAMColor.border,
                lineWidth: isFocused ? 1 : 0.75
            )
        )
        .fixedSize()
        #if os(iOS)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()

                    Button(String(localized: "Готово")) {
                        isFocused = false
                    }
                    .font(.system(.footnote, weight: .medium))
                }
            }
        #endif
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
