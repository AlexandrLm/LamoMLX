import SwiftUI

/// First-launch scenario in two steps: the welcome explains what the app is,
/// then the model step offers a starting checkpoint and either starts its
/// download or lets the user open the chat and decide later.
///
/// The scenario shows once per install (`completedKey`). ContentView owns the
/// flag and decides when to present this view.
struct OnboardingView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onComplete: () -> Void

    /// Marks the scenario as done in this install. The key is versioned so a
    /// future redesign can run its own flow once.
    static let completedKey = "onboardingCompleted.v1"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var step: Step = .welcome
    @State private var selectedID = ModelCatalog.suggestedVariant().id

    private enum Step: Int, CaseIterable {
        case welcome
        case model
    }

    /// One suggested starting checkpoint. Choices point at catalog variants,
    /// so size, cached state and device fit stay live.
    private struct Choice: Identifiable {
        let variant: ModelVariant
        let title: String
        let detail: String
        var id: String { variant.id }
    }

    private struct Feature {
        let icon: String
        let title: String
        let text: String
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            LAMColor.background.ignoresSafeArea()

            LAMDotField()
                .frame(height: 360)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .offset(y: -30)

            VStack(spacing: 0) {
                topBar

                ScrollView {
                    Group {
                        switch step {
                        case .welcome: welcomePage
                        case .model: modelPage
                        }
                    }
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 28)
                }
                .id(step)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lamAnimation(.easeOut(duration: 0.2), value: step)
        .task {
            library.refresh()
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        ZStack {
            // At the largest text sizes there is no room between the buttons.
            if !typeSize.isAccessibilitySize {
                Text(stepLabel)
                    .font(LAMFont.mono(10.5))
                    .tracking(0.8)
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
            }

            HStack {
                if step == .model {
                    Button {
                        go(to: .welcome)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))

                            Text(String(localized: "Назад"))
                                .font(LAMFont.label(12))
                        }
                        .foregroundStyle(LAMColor.textSecondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }

                Spacer(minLength: 8)

                Button {
                    onComplete()
                } label: {
                    Text(String(localized: "Пропустить"))
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textSecondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Открыть чат без знакомства"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    private var stepLabel: String {
        String(localized: "Шаг \(step.rawValue + 1) из \(Step.allCases.count)")
    }

    // MARK: - Welcome

    private var welcomePage: some View {
        let features = self.features

        return VStack(spacing: 0) {
            LAMWordmark(
                dotSize: 4.8,
                spacing: 4.2,
                animates: !reduceMotion
            )
            .padding(.top, 8)

            Text("Intelligence, locally.")
                .font(LAMFont.micro(9.5))
                .tracking(2.2)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textTertiary)
                .padding(.top, 20)

            Text(String(localized: "Ваш ИИ работает прямо на устройстве"))
                .font(LAMFont.display(typeSize.isAccessibilitySize ? 21 : 28))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 26)
                .accessibilityAddTraits(.isHeader)

            Text(
                String(
                    localized:
                        "Без аккаунта, сервера и облака. Модель скачивается один раз — дальше всё работает офлайн."
                )
            )
            .font(LAMFont.body(15))
            .foregroundStyle(LAMColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 460)
            .padding(.top, 12)

            CardSurface {
                VStack(spacing: 0) {
                    ForEach(Array(features.enumerated()), id: \.offset) { index, feature in
                        if index > 0 {
                            LAMDivider()
                                .padding(.leading, 62)
                        }

                        featureRow(feature)
                    }
                }
            }
            .padding(.top, 30)

            Button(String(localized: "Продолжить")) {
                go(to: .model)
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .padding(.top, 28)
        }
    }

    private var features: [Feature] {
        [
            Feature(
                icon: "lock.shield",
                title: String(localized: "Приватно"),
                text: String(localized: "Сообщения, история и документы остаются на устройстве.")
            ),
            Feature(
                icon: "wifi.slash",
                title: String(localized: "Работает офлайн"),
                text: String(localized: "После загрузки модели интернет не нужен.")
            ),
            Feature(
                icon: "square.grid.2x2",
                title: String(localized: "Больше, чем чат"),
                text: String(localized: "Блокноты по документам, инструменты и мини-приложения.")
            ),
        ]
    }

    private func featureRow(_ feature: Feature) -> some View {
        HStack(alignment: .top, spacing: 12) {
            LAMIconTile(systemName: feature.icon, side: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title)
                    .font(LAMFont.label(14))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(feature.text)
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Model

    private var choices: [Choice] {
        [
            Choice(
                variant: ModelCatalog.suggestedVariant(),
                title: String(localized: "Универсальная"),
                detail: String(
                    localized: "Чат, инструменты и работа с текстом. Подходит большинству устройств.")
            ),
            Choice(
                variant: .miniCPM5OneB4Bit,
                title: String(localized: "Компактная"),
                detail: String(localized: "Занимает меньше всего памяти и быстрее отвечает.")
            ),
            Choice(
                variant: .visionOptiQ4Bit,
                title: String(localized: "С изображениями"),
                detail: String(localized: "Понимает фото, скриншоты и страницы PDF.")
            ),
        ]
    }

    private var selectedVariant: ModelVariant {
        choices.first { $0.id == selectedID }?.variant ?? ModelCatalog.suggestedVariant()
    }

    private var modelPage: some View {
        let choices = self.choices
        let selected = selectedVariant
        let downloaded = library.isDownloaded(selected)
        let shortfall = downloaded ? nil : ModelLibrary.downloadShortfall(for: selected)
        let fit = ModelFitNote.make(for: selected)
        let canStart = shortfall == nil && fit?.isBlocking != true

        return VStack(spacing: 0) {
            Text(String(localized: "Выберите модель для старта"))
                .font(LAMFont.display(typeSize.isAccessibilitySize ? 21 : 26))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)

            Text(
                String(
                    localized:
                        "Она скачается один раз с Hugging Face. Потом приложение работает без интернета."
                )
            )
            .font(LAMFont.body(14.5))
            .foregroundStyle(LAMColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 440)
            .padding(.top, 10)

            CardSurface {
                VStack(spacing: 0) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        if index > 0 {
                            LAMDivider()
                                .padding(.leading, 54)
                        }

                        choiceRow(choice, isSelected: choice.id == selected.id)
                    }
                }
            }
            .padding(.top, 24)

            if let shortfall {
                LAMBanner(
                    role: .warning,
                    message: String(
                        localized:
                            "Не хватает места: нужно ещё ≈ \(ByteSizeFormatter.label(shortfall)). Выберите модель поменьше или освободите место на устройстве."
                    ),
                    style: .inline
                )
                .padding(.top, 12)
            } else if !downloaded, let free = library.availableDiskBytes {
                Text(
                    String(
                        localized: "Свободно на устройстве: ≈ \(ByteSizeFormatter.label(free))")
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .padding(.top, 12)
            }

            Button(
                downloaded
                    ? String(localized: "Начать чат")
                    : String(localized: "Скачать и начать")
            ) {
                model.startModelFromOnboarding(selected)
                onComplete()
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(!canStart)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 24)

            Button(String(localized: "Выберу позже")) {
                onComplete()
            }
            .buttonStyle(.plain)
            .font(LAMFont.label(12.5))
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .padding(.top, 8)
            .accessibilityHint(
                String(
                    localized:
                        "Открыть чат без скачивания. Модель загрузится при первом сообщении."
                ))
        }
    }

    private func choiceRow(_ choice: Choice, isSelected: Bool) -> some View {
        let variant = choice.variant
        let downloaded = library.isDownloaded(variant)
        let fit = ModelFitNote.make(for: variant)

        return Button {
            guard selectedID != choice.id else { return }
            selectedID = choice.id
        } label: {
            HStack(alignment: .top, spacing: 12) {
                selectionMark(isSelected: isSelected)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(choice.title)
                            .font(LAMFont.label(14.5))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)

                        if variant.id == ModelCatalog.suggestedVariant().id {
                            LAMBadge(
                                text: String(localized: "Рекомендуем"),
                                tint: LAMColor.accent,
                                fill: .tinted(LAMColor.accent),
                                borderTint: .clear,
                                size: .compact,
                                tracking: 0.3
                            )
                        }

                        if downloaded {
                            LAMBadge(
                                text: String(localized: "Скачано"),
                                tint: LAMColor.textSecondary,
                                fill: .none,
                                size: .compact,
                                tracking: 0.3
                            )
                        }

                        Spacer(minLength: 0)
                    }

                    Text(verbatim: "\(variant.title) · \(variant.approximateSize)")
                        .font(LAMFont.mono(10.5))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text(choice.detail)
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let fit, fit.isBlocking {
                        Label(fit.text, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(.caption2))
                            .foregroundStyle(LAMColor.warning)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? LAMColor.wash(LAMColor.accent, 0.07) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(LAMPressableStyle(highlight: LAMColor.textPrimary.opacity(0.05)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            rowAccessibilityLabel(for: choice, isDownloaded: downloaded, fit: fit)
        )
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(
            isSelected ? "" : String(localized: "Выбрать эту модель"))
    }

    /// Same radio mark as the model picker: a leading slot is found faster
    /// than a trailing checkmark.
    private func selectionMark(isSelected: Bool) -> some View {
        ZStack {
            if isSelected {
                Circle()
                    .fill(LAMColor.accent)

                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(colorScheme == .dark ? LAMColor.onSignal : Color.white)
            } else {
                Circle()
                    .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    private func rowAccessibilityLabel(
        for choice: Choice,
        isDownloaded: Bool,
        fit: ModelFitNote?
    ) -> String {
        var parts = [choice.title, choice.variant.title, choice.variant.approximateSize]
        if isDownloaded {
            parts.append(String(localized: "скачано"))
        }
        if let fit {
            parts.append(fit.text)
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Actions

    private func go(to next: Step) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            step = next
        }
    }
}

#if DEBUG
    #Preview("Первый запуск") {
        OnboardingView(
            model: .preview(),
            library: .preview(downloaded: []),
            onComplete: {}
        )
    }
#endif
