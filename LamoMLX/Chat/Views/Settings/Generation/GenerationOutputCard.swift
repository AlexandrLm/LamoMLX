import SwiftUI

/// How much the model may say, how much context it keeps and how that maps
/// onto device memory. Unsafe context presets stay visible but disabled, so
/// the screen explains why a large window is unavailable on this device.
struct GenerationOutputCard: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant
    var physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)

    init(
        draft: Binding<GenerationSettings>,
        variant: ModelVariant,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) {
        self._draft = draft
        self.variant = variant
        self.physicalMemory = physicalMemory
    }

    private var geometry: ModelGeometry { variant.geometry }
    private var weightsBytes: Int { variant.weightsBytes }

    private var recommended: GenerationSettings {
        variant.recommendedSettings(physicalMemory: physicalMemory)
    }

    var body: some View {
        SettingsCard(
            title: String(localized: "Ответ и контекст"),
            icon: "text.append",
            subtitle: String(localized: "\(draft.contextTokens / 1024)K окно")
        ) {
            maxTokensControl

            LAMDivider()

            contextHeader
            contextChips
            safeContextNote
            budgetSummary

            LAMDivider()

            memoryHeader
            GenerationMemoryPanel(
                draft: $draft, weightsBytes: weightsBytes, geometry: geometry,
                physicalMemory: physicalMemory)

            LAMDivider()

            resetRow
        }
    }

    // MARK: - Answer length

    private var maxTokenLimit: Int {
        GenerationSettings.maxOutputTokens(for: draft.contextTokens)
    }

    private var maxTokenPresets: [Int] {
        let presets = [
            512, 1024, 2048, 4096, 8192, 16_384, 32_768, 65_536, 131_072,
            262_144, 524_288, 1_048_576,
        ].filter { $0 < maxTokenLimit && $0 >= 512 }
        return presets + [maxTokenLimit]
    }

    private var maxTokensControl: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 6) {
                    Text(String(localized: "Максимум ответа"))
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(LAMColor.textPrimary)

                    SettingsInfoButton(
                        help: SettingsHelp(
                            title: String(localized: "Максимум ответа"),
                            text: String(localized: "Введите число или выберите пресет. Доступно всё окно контекста; промпт и ответ делят его, и ответ может закончиться раньше.")
                        ),
                        side: 16
                    )
                }

                Spacer(minLength: 8)

                GenerationTokenField(
                    value: $draft.maxTokens,
                    range: 128...maxTokenLimit,
                    step: 128
                )
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 64), spacing: 6)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(maxTokenPresets, id: \.self) { tokens in
                    tokenPreset(tokens)
                }
            }
        }
    }

    private func tokenPreset(_ tokens: Int) -> some View {
        let isSelected = draft.maxTokens == tokens

        return Button {
            draft.maxTokens = tokens
        } label: {
            LAMChoiceChip(
                title: tokenLabel(tokens),
                isSelected: isSelected,
                fillsWidth: true,
                rounded: true
            )
        }
        .buttonStyle(LAMPressableStyle(scale: 0.98))
        .accessibilityLabel(String(localized: "\(tokens) токенов"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tokenLabel(_ tokens: Int) -> String {
        if tokens >= 1_048_576 { return "1M" }
        return tokens >= 1024 ? "\(tokens / 1024)K" : "\(tokens)"
    }

    // MARK: - Context window

    private var contextHeader: some View {
        CardSectionHeader(
            title: String(localized: "Окно контекста"),
            help: SettingsHelp(
                title: String(localized: "Окно контекста"),
                text: String(
                    localized: "Сколько токенов модель удерживает между сообщениями. Больше окна — больше памяти под KV-кэш."
                )
            )
        ) {
            Text("KV ≈ \(ByteSizeFormatter.label(draft.estimatedKVCacheBytes(geometry: geometry)))")
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
        }
    }

    private var contextChips: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 74), spacing: 6)],
            alignment: .leading,
            spacing: 6
        ) {
            ForEach(variant.contextOptions, id: \.self) { tokens in
                let isSelected = draft.contextTokens == tokens
                let isSafe = variant.fitsInMemory(
                    contextTokens: tokens, physicalMemory: physicalMemory)

                Button {
                    selectContext(tokens)
                } label: {
                    LAMChoiceChip(
                        title: contextLabel(tokens),
                        isSelected: isSelected,
                        fillsWidth: true,
                        rounded: true
                    )
                }
                .buttonStyle(LAMPressableStyle(scale: 0.98))
                .disabled(!isSafe)
                .opacity(isSafe ? 1 : 0.4)
                .accessibilityLabel(String(localized: "Окно \(tokens / 1024) тысяч токенов"))
                .accessibilityValue(
                    isSafe ? "" : String(localized: "Не помещается в память устройства")
                )
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var safeContextNote: some View {
        let lowest = variant.contextOptions.first ?? ModelCatalog.defaultContextTokens
        let cap = variant.contextOptions.last ?? variant.maxContextTokens
        let safeMax = variant.maxSafeContextTokens(physicalMemory: physicalMemory)
        let weightsFit = variant.fitsInMemory(
            contextTokens: lowest, physicalMemory: physicalMemory)

        return Group {
            if !weightsFit {
                Text(
                    String(
                        localized:
                            "Веса модели больше безопасного лимита памяти устройства — загрузка может остановить приложение."
                    )
                )
                .foregroundStyle(LAMColor.warning)
            } else if safeMax < cap {
                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        String(localized: "Безопасный максимум контекста на этом устройстве:")
                            + " " + contextLabel(safeMax)
                    )
                    .foregroundStyle(LAMColor.warning)
                    Text(
                        String(
                            localized:
                                "Большее окно не поместится в память вместе с весами и KV-кэшем."
                        )
                    )
                    .foregroundStyle(LAMColor.textTertiary)
                }
            }
        }
        .font(LAMFont.mono(9.5))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var budgetSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "Бюджет ответа"))
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text("\(draft.maxTokens.formatted()) / \(draft.contextTokens.formatted())")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            LAMProgressBar(value: outputShare)
        }
    }

    private var outputShare: Double {
        Double(draft.maxTokens) / Double(max(draft.contextTokens, 1))
    }

    private func contextLabel(_ tokens: Int) -> String {
        tokens >= 1_048_576 ? "1M" : "\(tokens / 1024)K"
    }

    private func selectContext(_ tokens: Int) {
        guard draft.contextTokens != tokens else { return }
        guard variant.fitsInMemory(contextTokens: tokens, physicalMemory: physicalMemory) else {
            return
        }
        draft.contextTokens = tokens
        draft.maxTokens = min(
            draft.maxTokens,
            GenerationSettings.maxOutputTokens(for: tokens)
        )
    }

    // MARK: - Memory

    private var memoryHeader: some View {
        CardSectionHeader(title: String(localized: "Память")) {
            Text("≈ \(ByteSizeFormatter.label(estimatedTotalBytes))")
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var estimatedTotalBytes: Int {
        GenerationMemoryBudget.usedBytes(
            weightsBytes: weightsBytes,
            geometry: geometry,
            contextTokens: draft.contextTokens
        )
    }

    // MARK: - Reset

    private var resetRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(String(localized: "Применяется к следующему ответу"))
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button(String(localized: "Сбросить")) {
                resetSettings()
            }
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            .disabled(
                !GenerationDraft.isCustomized(
                    draft, for: variant, physicalMemory: physicalMemory)
            )
            .help(
                String(
                    localized:
                        "Вернуть рекомендованные для модели параметры, сохранив системный промпт"
                )
            )
        }
    }

    /// Keeps the prompt when the numeric settings go back to the model's
    /// recommendations.
    private func resetSettings() {
        var reset = recommended
        reset.systemPrompt = draft.systemPrompt
        draft = reset
    }
}
