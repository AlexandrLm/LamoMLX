import SwiftUI

// MARK: - Model switcher

/// Единственная кнопка смены модели: короткое имя семейства и живая фаза,
/// пока модель работает. В покое фаза не показывается, чтобы заголовок
/// оставался спокойным.
struct ModelSwitcher: View {
    let model: ChatModel
    let onTap: () -> Void

    var body: some View {
        let style = ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating)

        Button(action: onTap) {
            // Equal side slots keep the model name exactly in the centre
            // of the button and of the toolbar item.
            HStack(spacing: 8) {
                phaseIndicator
                    .frame(width: 12, height: 12)

                DotMatrixText(
                    text: modelTitle,
                    dotSize: 1.25,
                    spacing: 1.25,
                    color: LAMColor.textPrimary
                )
                .layoutPriority(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: 12, height: 12)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(
            LAMPressableStyle(
                shape: .capsule,
                highlight: LAMColor.surfaceMuted,
                animation: .easeOut(duration: 0.16)
            )
        )
        .lamAnimation(.smooth(duration: 0.28), value: model.variant.id)
        #if os(macOS)
            .keyboardShortcut("k", modifiers: .command)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Модель \(model.variant.title), \(style.label)"))
        .accessibilityHint(String(localized: "Выбрать другую модель"))
        .help(String(localized: "Сменить модель"))
    }

    private var modelTitle: String {
        ModelCatalog.family(for: model.variant)?.title ?? model.variant.title
    }

    /// The phase is shown only by the indicator: a progress ring while
    /// downloading, a pulsing dot while loading or answering, red on failure.
    @ViewBuilder
    private var phaseIndicator: some View {
        switch model.phase {
        case .downloading(let progress):
            ZStack {
                Circle()
                    .stroke(LAMColor.borderStrong, lineWidth: 1.5)

                Circle()
                    .trim(from: 0, to: max(0.04, min(1, progress)))
                    .stroke(
                        LAMColor.accent,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
            .animation(.easeOut(duration: 0.2), value: progress)
            .accessibilityHidden(true)
        case .loading:
            LAMSignalDot(color: LAMColor.accent, diameter: 6, pulses: true)
        case .failed:
            LAMSignalDot(color: LAMColor.danger, diameter: 6)
        case .idle:
            LAMSignalDot(color: LAMColor.textTertiary, diameter: 5)
        case .ready:
            LAMSignalDot(
                color: LAMColor.accent,
                diameter: 6,
                pulses: model.isGenerating
            )
        }
    }
}
