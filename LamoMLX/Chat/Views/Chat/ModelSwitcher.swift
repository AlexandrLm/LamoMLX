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
                StatusDot(color: dotColor, isActive: style.isActive)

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
            .lamAnimation(.easeOut(duration: 0.22), value: caption)
            .lamAnimation(.easeOut(duration: 0.22), value: dotColor)
            .contentShape(Capsule())
        }
        .buttonStyle(ModelSwitcherButtonStyle())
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
            return progress.formatted(.percent.precision(.fractionLength(0)))
        case .loading:
            return String(localized: "загрузка")
        case .failed:
            return String(localized: "ошибка")
        case .idle, .ready:
            return nil
        }
    }
}

/// Quiet press feedback for the title control: no chrome until touched.
private struct ModelSwitcherButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(LAMColor.surfaceMuted.opacity(configuration.isPressed ? 1 : 0))
            }
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

// MARK: - Status dot

/// Маленькая точка статуса; во время работы мягко пульсирует.
struct StatusDot: View {
    let color: Color
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isActive, !reduceMotion {
                Circle()
                    .fill(color)
                    .phaseAnimator([0.35, 1.0]) { content, phase in
                        content
                            .opacity(phase)
                            .scaleEffect(0.7 + 0.3 * phase)
                    } animation: { _ in
                        .easeInOut(duration: 0.7)
                    }
            } else {
                Circle().fill(color)
            }
        }
        .frame(width: 5, height: 5)
        .accessibilityHidden(true)
    }
}
