import SwiftUI

/// How much the model may say, how much context it keeps and how that maps
/// onto device memory.
struct GenerationOutputCard: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int

    private var defaults: GenerationSettings { GenerationDraft.defaults }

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
            budgetSummary

            LAMDivider()

            memoryHeader
            GenerationMemoryPanel(draft: $draft, weightsBytes: weightsBytes)

            LAMDivider()

            resetRow
        }
    }

    // MARK: - Answer length

    private var maxTokenLimit: Int {
        GenerationSettings.maxOutputTokens(for: draft.contextTokens)
    }

    private var maxTokenPresets: [Int] {
        [512, 1024, 2048, 4096, 8192, 16_384].filter { $0 <= maxTokenLimit }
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
                            text: String(localized: "Введите число или выберите пресет. Ответ может закончиться раньше.")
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

            HStack(spacing: 6) {
                ForEach(maxTokenPresets, id: \.self) { tokens in
                    tokenPreset(tokens)
                }

                Spacer(minLength: 0)
            }
        }
    }

    private func tokenPreset(_ tokens: Int) -> some View {
        let isSelected = draft.maxTokens == tokens

        return Button {
            draft.maxTokens = tokens
        } label: {
            Text(tokenLabel(tokens))
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .foregroundStyle(
                    isSelected ? LAMColor.onSignal : LAMColor.textSecondary
                )
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(
                        isSelected ? LAMColor.signal : LAMColor.surfaceMuted
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.clear : LAMColor.border,
                        lineWidth: 0.75
                    )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(tokens) токенов"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tokenLabel(_ tokens: Int) -> String {
        tokens >= 1024 ? "\(tokens / 1024)K" : "\(tokens)"
    }

    // MARK: - Context window

    private var contextHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            CardSectionLabel(title: String(localized: "Окно контекста"))

            SettingsInfoButton(
                help: SettingsHelp(
                    title: String(localized: "Окно контекста"),
                    text: String(
                        localized: "Сколько токенов модель удерживает между сообщениями. Больше окна — больше памяти под KV-кэш."
                    )
                ),
                side: 16
            )

            Spacer(minLength: 8)

            Text("KV ≈ \(ByteSizeFormatter.label(draft.estimatedKVCacheBytes))")
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
        }
    }

    private var contextChips: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 74), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(contextOptions, id: \.self) { tokens in
                let isSelected = draft.contextTokens == tokens

                Button {
                    selectContext(tokens)
                } label: {
                    Text("\(tokens / 1024)K")
                        .font(.system(.caption, design: .monospaced, weight: .medium))
                        .foregroundStyle(
                            isSelected ? LAMColor.onSignal : LAMColor.textSecondary
                        )
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isSelected
                                        ? LAMColor.signal : LAMColor.surfaceMuted
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.clear : LAMColor.border,
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Окно \(tokens / 1024) тысяч токенов"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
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

    private var contextOptions: [Int] {
        #if os(iOS)
            // 131K/262K KV-cache does not fit phones or most iPads.
            return GenerationSettings.contextOptions.filter { $0 <= 65_536 }
        #else
            return GenerationSettings.contextOptions
        #endif
    }

    private func selectContext(_ tokens: Int) {
        guard draft.contextTokens != tokens else { return }
        draft.contextTokens = tokens
        draft.maxTokens = min(
            draft.maxTokens,
            GenerationSettings.maxOutputTokens(for: tokens)
        )
    }

    // MARK: - Memory

    private var memoryHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            CardSectionLabel(title: String(localized: "Память"))

            Spacer(minLength: 8)

            Text("≈ \(ByteSizeFormatter.label(estimatedTotalBytes))")
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var estimatedTotalBytes: Int {
        weightsBytes + draft.estimatedKVCacheBytes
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
            .disabled(!GenerationDraft.isCustomized(draft))
            .help(String(localized: "Вернуть параметры по умолчанию, сохранив системный промпт"))
        }
    }

    /// Keeps the prompt when the numeric settings go back to their defaults.
    private func resetSettings() {
        var reset = defaults
        reset.systemPrompt = draft.systemPrompt
        draft = reset
    }
}
