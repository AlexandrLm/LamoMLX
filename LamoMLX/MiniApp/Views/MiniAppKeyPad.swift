#if os(iOS)
    import SwiftUI

    /// Keys for a page written for a keyboard. Holding one repeats it, like on
    /// a real keyboard.
    struct MiniAppKeyPad: View {
        let keys: [MiniAppKey]
        let onPress: (MiniAppKey, Bool) -> Void

        private var hasRows: Bool { keys.contains(.up) || keys.contains(.down) }

        var body: some View {
            HStack(alignment: .bottom, spacing: 24) {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    if hasRows {
                        GridRow {
                            space
                            key(.up)
                            space
                        }
                    }
                    GridRow {
                        key(.left)
                        if hasRows { key(.down) }
                        key(.right)
                    }
                }
                if keys.contains(.space) {
                    Spacer(minLength: 0)
                    key(.space)
                }
            }
            .frame(maxWidth: keys.contains(.space) ? 420 : nil)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }

        private var space: some View { Color.clear.frame(width: 1, height: 1) }

        @ViewBuilder
        private func key(_ key: MiniAppKey) -> some View {
            if keys.contains(key) {
                PadKey(key: key) { onPress(key, $0) }
            } else {
                space
            }
        }
    }

    private struct PadKey: View {
        let key: MiniAppKey
        let onPress: (Bool) -> Void

        @State private var isDown = false
        @State private var repeating: Task<Void, Never>?

        private let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

        var body: some View {
            DotMatrixText(
                text: "", layout: DotMatrixFont.layout(rows: rows, dotSize: 3, spacing: 1),
                dotSize: 3, spacing: 1)
                .frame(width: 72, height: 56)
                .background(LAMColor.textPrimary.opacity(isDown ? 0.22 : 0.09), in: shape)
                .contentShape(shape)
                // A tap would come only after the finger is lifted.
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in press() }
                        .onEnded { _ in release() })
                .onDisappear(perform: release)
                .sensoryFeedback(.impact(weight: .light), trigger: isDown) { _, isDown in isDown }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits([.isButton, .isKeyboardKey])
                .accessibilityAction {
                    press()
                    release()
                }
        }

        private func press() {
            guard !isDown else { return }
            isDown = true
            onPress(true)
            repeating = Task {
                try? await Task.sleep(for: .milliseconds(350))
                while !Task.isCancelled {
                    onPress(true)
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
        }

        private func release() {
            guard isDown else { return }
            isDown = false
            repeating?.cancel()
            repeating = nil
            onPress(false)
        }

        private var label: String {
            switch key {
            case .left: String(localized: "Влево")
            case .up: String(localized: "Вверх")
            case .down: String(localized: "Вниз")
            case .right: String(localized: "Вправо")
            case .space: String(localized: "Действие")
            }
        }

        private var rows: [String] {
            switch key {
            case .left: ["..#", ".#.", "#..", ".#.", "..#"]
            case .right: ["#..", ".#.", "..#", ".#.", "#.."]
            case .up: ["..#..", ".#.#.", "#...#"]
            case .down: ["#...#", ".#.#.", "..#.."]
            case .space: [".###.", "#####", "#####", "#####", ".###."]
            }
        }
    }
#endif
