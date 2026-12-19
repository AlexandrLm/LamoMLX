import SwiftUI

/// How much context the model keeps, how much of it an answer may use and
/// what that costs in device memory — in that order, because the window caps
/// the answer and both drive the memory estimate. Unsafe context presets stay
/// visible but disabled, so the screen explains why a large window is
/// unavailable on this device.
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

    var body: some View {
        SettingsCard(
            title: String(localized: "Ответ и контекст"),
            icon: "text.append",
            spacing: 10,
            verticalPadding: 12
        ) {
            contextSection

            LAMDivider()

            if variant.supportsKVCompression {
                compressionSection

                LAMDivider()
            }

            answerSection

            LAMDivider()

            GenerationMemoryPanel(
                draft: $draft,
                weightsBytes: variant.weightsBytes,
                geometry: variant.geometry,
                physicalMemory: physicalMemory
            )
        }
    }

    // MARK: - Context window

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionHeader(
                title: String(localized: "Окно контекста"),
                help: SettingsHelp(
                    title: String(localized: "Окно контекста"),
                    text: String(
                        localized: "Сколько токенов модель удерживает между сообщениями. Больше окна — больше памяти под KV-кэш."
                    )
                )
            )

            LazyVGrid(
                // Four even columns: the presets are powers of two, so
                // they fill whole rows instead of leaving a ragged tail.
                columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(variant.contextOptions, id: \.self) { tokens in
                    contextChip(tokens)
                }
            }

            safeContextNote
        }
    }

    private func contextChip(_ tokens: Int) -> some View {
        let isSelected = draft.contextTokens == tokens
        let isSafe = variant.fitsInMemory(contextTokens: tokens, physicalMemory: physicalMemory)

        return Button {
            selectContext(tokens)
        } label: {
            LAMChoiceChip(
                title: Self.tokenLabel(tokens),
                isSelected: isSelected,
                fillsWidth: true
            )
        }
        .buttonStyle(LAMPressableStyle(scale: 0.97))
        .disabled(!isSafe)
        .opacity(isSafe ? 1 : 0.35)
        .accessibilityLabel(String(localized: "Окно \(tokens / 1024) тысяч токенов"))
        .accessibilityValue(isSafe ? "" : String(localized: "Не помещается в память устройства"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var safeContextNote: some View {
        let lowest = variant.contextOptions.first ?? ModelCatalog.defaultContextTokens
        let cap = variant.contextOptions.last ?? variant.maxContextTokens
        let safeMax = variant.maxSafeContextTokens(physicalMemory: physicalMemory)

        if !variant.fitsInMemory(contextTokens: lowest, physicalMemory: physicalMemory) {
            note(
                String(
                    localized:
                        "Веса модели больше безопасного лимита памяти устройства — загрузка может остановить приложение."
                )
            )
        } else if safeMax < cap {
            note(
                String(localized: "Безопасный максимум контекста на этом устройстве:")
                    + " " + Self.tokenLabel(safeMax)
            )
        }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(LAMFont.mono(9.5))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func selectContext(_ tokens: Int) {
        guard draft.contextTokens != tokens,
            variant.fitsInMemory(contextTokens: tokens, physicalMemory: physicalMemory)
        else { return }
        draft.contextTokens = tokens
        draft.maxTokens = min(draft.maxTokens, GenerationSettings.maxOutputTokens(for: tokens))
    }

    // MARK: - Long-context compression

    /// Shown only for families whose cache is heavy enough to matter.
    private var compressionSection: some View {
        let full = variant.geometry.kvCacheBytes(contextTokens: draft.contextTokens)
        let compressed = variant.geometry.compressedKVCacheBytes(
            contextTokens: draft.contextTokens)

        return VStack(alignment: .leading, spacing: 8) {
            SettingsToggleRow(
                title: String(localized: "Сжимать длинный контекст"),
                isOn: $draft.compressLongContext,
                help: SettingsHelp(
                    title: String(localized: "Сжатие KV-кэша"),
                    text: String(
                        localized:
                            "Когда диалог длиннее 4K токенов, кэш внимания сжимается примерно в 2,7 раза (TurboQuant). Короткие чаты работают как раньше; в длинных ответ печатается немного медленнее. Качество почти не меняется."
                    )
                )
            )

            if draft.compressLongContext, compressed < full {
                note(
                    String(
                        localized:
                            "На полном окне KV-кэш ≈ \(ByteSizeFormatter.label(compressed)) вместо \(ByteSizeFormatter.label(full))."
                    )
                )
            }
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
        ].filter { $0 < maxTokenLimit }
        return presets + [maxTokenLimit]
    }

    private var answerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionHeader(
                title: String(localized: "Максимум ответа"),
                help: SettingsHelp(
                    title: String(localized: "Максимум ответа"),
                    text: String(localized: "Введите число или выберите пресет. Доступно всё окно контекста; промпт и ответ делят его, и ответ может закончиться раньше.")
                )
            ) {
                GenerationTokenField(
                    value: $draft.maxTokens,
                    range: 128...maxTokenLimit,
                    step: 128
                )
            }

            // One scrollable row instead of a wrapping grid: presets are a
            // shortcut, the field above is the precise control.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(maxTokenPresets, id: \.self) { tokens in
                        tokenPreset(tokens)
                    }
                }
            }
            .scrollClipDisabled()

            budgetBar
        }
    }

    private func tokenPreset(_ tokens: Int) -> some View {
        let isSelected = draft.maxTokens == tokens

        return Button {
            draft.maxTokens = tokens
        } label: {
            LAMChoiceChip(title: Self.tokenLabel(tokens), isSelected: isSelected)
        }
        .buttonStyle(LAMPressableStyle(scale: 0.97))
        .accessibilityLabel(String(localized: "\(tokens) токенов"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Share of the window one answer may take, as a thin meter with the
    /// numbers beside it rather than a separate block.
    private var budgetBar: some View {
        HStack(spacing: 10) {
            LAMProgressBar(
                value: Double(draft.maxTokens) / Double(max(draft.contextTokens, 1)),
                label: String(localized: "Бюджет ответа")
            )

            Text("\(Self.tokenLabel(draft.maxTokens)) / \(Self.tokenLabel(draft.contextTokens))")
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }

    // MARK: - Formatting

    static func tokenLabel(_ tokens: Int) -> String {
        if tokens >= 1_048_576 { return "1M" }
        if tokens >= 1024, tokens % 1024 == 0 { return "\(tokens / 1024)K" }
        return tokens.formatted()
    }
}
