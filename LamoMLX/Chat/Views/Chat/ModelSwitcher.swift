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
        let dotColor = model.isGenerating ? LAMColor.accent : style.dot
        let caption = phaseCaption

        Button(action: onTap) {
            HStack(spacing: 6) {
                LAMSignalDot(
                    color: dotColor,
                    diameter: 5,
                    pulses: style.isActive
                )

                Text(modelTitle)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                    .contentTransition(.opacity)

                if let caption {
                    Text(caption)
                        .font(LAMFont.body(10.5))
                        .foregroundStyle(
                            model.phase.isFailure ? LAMColor.danger : LAMColor.textTertiary
                        )
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .lamAnimation(.easeOut(duration: 0.22), value: caption)
            .lamAnimation(.easeOut(duration: 0.22), value: dotColor)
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

    /// At rest the family name says enough; the phase appears only while the
    /// model is busy or failed.
    private var phaseCaption: String? {
        if model.isGenerating {
            return String(localized: "отвечает")
        }

        switch model.phase {
        case .downloading(let progress):
            return LAMFormat.percent(progress)
        case .loading:
            return String(localized: "загрузка")
        case .failed:
            return String(localized: "ошибка")
        case .idle, .ready:
            return nil
        }
    }
}
