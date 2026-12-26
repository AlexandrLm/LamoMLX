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
    @State private var step: Step
    @State private var selectedID = ModelCatalog.suggestedVariant().id

    enum Step: Int, CaseIterable {
        case welcome
        case model
    }

    init(
        model: ChatModel, library: ModelLibrary, step: Step = .welcome,
        onComplete: @escaping () -> Void
    ) {
        self.model = model
        self.library = library
        self.onComplete = onComplete
        _step = State(initialValue: step)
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
                    .padding(.vertical, 24)
                }
                .id(step)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                // A short page stands in the middle, a long one starts at the top.
                .defaultScrollAnchor(.center, for: .alignment)
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lamAnimation(LAMMotion.fade, value: step)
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
                    .font(LAMFont.caption)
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
                                .font(LAMFont.icon(.regular, .semibold))

                            Text(String(localized: "Назад"))
                                .font(LAMFont.label)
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
                        .font(LAMFont.label)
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

    // MARK: - Bottom bar

    /// The way forward stays at the same place on both steps.
    private var bottomBar: some View {
        VStack(spacing: 4) {
            switch step {
            case .welcome:
                Button(String(localized: "Продолжить")) { go(to: .model) }
                    .buttonStyle(LAMPrimaryButtonStyle(size: .large))
                    .keyboardShortcut(.defaultAction)
            case .model:
                startButton
                laterButton
            }
        }
        .frame(maxWidth: 400)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, step == .welcome ? 16 : 4)
        .background(LAMColor.background)
    }

    private var startButton: some View {
        let selected = selectedVariant
        let downloaded = library.isDownloaded(selected)
        let hasRoom = downloaded || ModelLibrary.downloadShortfall(for: selected) == nil
        let isBlocked = ModelFitNote.make(for: selected)?.isBlocking == true

        return Button(
            downloaded
                ? String(localized: "Начать чат")
                : String(localized: "Скачать и начать")
        ) {
            model.startModelFromOnboarding(selected)
            onComplete()
        }
        .buttonStyle(LAMPrimaryButtonStyle(size: .large))
        .disabled(!hasRoom || isBlocked)
        .keyboardShortcut(.defaultAction)
    }

    private var laterButton: some View {
        Button(String(localized: "Выберу позже")) {
            onComplete()
        }
        .buttonStyle(.plain)
        .font(LAMFont.label)
        .foregroundStyle(LAMColor.textSecondary)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityHint(
            String(
                localized:
                    "Открыть чат без скачивания. Модель загрузится при первом сообщении."
            ))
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
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .padding(.top, 20)

            Text(String(localized: "Ваш ИИ работает прямо на устройстве"))
                .font(typeSize.isAccessibilitySize ? LAMFont.title : LAMFont.largeTitle)
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 24)
                .accessibilityAddTraits(.isHeader)

            Text(
                String(
                    localized:
                        "Без аккаунта, сервера и облака. Модель скачивается один раз — дальше всё работает офлайн."
                )
            )
            .font(LAMFont.row)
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
            .padding(.top, 32)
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

            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(feature.text)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Model

    /// The system model is offered only where it can really be the start: ready,
    /// and speaking the language of the app.
    private var choices: [Choice] {
        let builtIn = Choice(
            variant: .system,
            title: String(localized: "Встроенная"),
            detail: String(
                localized: "Модель Apple уже есть на устройстве: ничего скачивать не нужно."))
        let isOffered = SystemModel.isAvailable && SystemModel.speaksInterfaceLanguage

        return [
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
        ] + (isOffered ? [builtIn] : [])
    }

    private var selectedVariant: ModelVariant {
        choices.first { $0.id == selectedID }?.variant ?? ModelCatalog.suggestedVariant()
    }

    private var modelPage: some View {
        let choices = self.choices
        let selected = selectedVariant
        let downloaded = library.isDownloaded(selected)
        let shortfall = downloaded ? nil : ModelLibrary.downloadShortfall(for: selected)

        return VStack(spacing: 0) {
            Text(String(localized: "Выберите модель для старта"))
                .font(typeSize.isAccessibilitySize ? LAMFont.title : LAMFont.largeTitle)
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)

            Text(
                selected.isSystem
                    ? String(
                        localized: "Она уже есть на устройстве и работает без интернета.")
                    : String(
                        localized:
                            "Она скачается один раз с Hugging Face. Потом приложение работает без интернета."
                    )
            )
            .font(LAMFont.row)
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
                            "Не хватает места: нужно ещё ≈ \(ByteSizeFormatter.file(shortfall)). Выберите модель поменьше или освободите место на устройстве."
                    ),
                    style: .inline
                )
                .padding(.top, 12)
            } else if !downloaded, let free = library.availableDiskBytes {
                Text(
                    String(
                        localized: "Свободно на устройстве: ≈ \(ByteSizeFormatter.file(free))")
                )
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textTertiary)
                .padding(.top, 12)
            }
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
                LAMRadioMark(isSelected: isSelected)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(choice.title)
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)

                        if variant.id == ModelCatalog.suggestedVariant().id {
                            LAMBadge(text: String(localized: "Рекомендуем"))
                        }

                        if downloaded, !variant.isSystem {
                            LAMBadge(text: String(localized: "Скачано"))
                        }

                        Spacer(minLength: 0)
                    }

                    Text(verbatim: "\(variant.title) · \(variant.approximateSize)")
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text(choice.detail)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let fit, fit.isBlocking {
                        LAMBanner(role: .warning, message: fit.text, style: .inline)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.lamRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            rowAccessibilityLabel(for: choice, isDownloaded: downloaded, fit: fit)
        )
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(
            isSelected ? "" : String(localized: "Выбрать эту модель"))
    }

    private func rowAccessibilityLabel(
        for choice: Choice,
        isDownloaded: Bool,
        fit: ModelFitNote?
    ) -> String {
        var parts = [choice.title, choice.variant.title, choice.variant.approximateSize]
        if isDownloaded, !choice.variant.isSystem {
            parts.append(String(localized: "скачано"))
        }
        if let fit {
            parts.append(fit.text)
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Actions

    private func go(to next: Step) {
        withLAMAnimation(LAMMotion.fade) {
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
