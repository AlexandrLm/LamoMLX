import SwiftUI

/// How much context the model keeps, how long an answer may run and what that
/// costs in memory — in that order, because the window caps the answer and
/// both drive the estimate. Windows that do not fit this device stay in the
/// row, dimmed, so it is clear why a large one is unavailable.
struct GenerationContextSection: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant
    let physicalMemory: Int

    @Namespace private var selection

    var body: some View {
        VStack(spacing: 0) {
            GenerationSectionLabel(title: String(localized: "Ответ и контекст"))

            contextRow

            if variant.supportsKVCompression {
                compressionRow
            }

            answerRow

            GenerationRow(showsDivider: false) {
                GenerationMemoryPanel(
                    draft: $draft,
                    weightsBytes: variant.weightsBytes,
                    geometry: variant.geometry,
                    physicalMemory: physicalMemory
                )
            }
        }
    }

    // MARK: - Context window

    private var contextRow: some View {
        GenerationRow {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    GenerationLabel(
                        title: String(localized: "Окно контекста"),
                        help: SettingsHelp(
                            title: String(localized: "Окно контекста"),
                            text: String(
                                localized:
                                    "Сколько токенов модель удерживает между сообщениями. Больше окна — больше памяти под KV-кэш."
                            )
                        )
                    )

                    Spacer(minLength: 8)

                    if let safeNote {
                        Text(safeNote)
                            .font(LAMFont.mono(11))
                            .foregroundStyle(LAMColor.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                contextPicker
            }
        }
    }

    /// Every preset in one row. The chosen one is bright with a signal dot
    /// under it; the dot slides to the next choice.
    private var contextPicker: some View {
        HStack(spacing: 0) {
            ForEach(variant.contextOptions, id: \.self) { tokens in
                contextOption(tokens)
            }
        }
        .lamAnimation(.spring(response: 0.3, dampingFraction: 0.8), value: draft.contextTokens)
        .sensoryFeedback(.selection, trigger: draft.contextTokens)
    }

    private func contextOption(_ tokens: Int) -> some View {
        let isSelected = draft.contextTokens == tokens
        let fits = variant.fitsInMemory(contextTokens: tokens, physicalMemory: physicalMemory)

        return Button {
            selectContext(tokens)
        } label: {
            VStack(spacing: 6) {
                Text(Self.tokenLabel(tokens))
                    .font(.system(.footnote, design: .monospaced, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? LAMColor.textPrimary : LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                ZStack {
                    Circle()
                        .fill(LAMColor.border)
                        .frame(width: 3, height: 3)

                    if isSelected {
                        Circle()
                            .fill(LAMColor.accent)
                            .frame(width: 6, height: 6)
                            .matchedGeometryEffect(id: "context", in: selection)
                    }
                }
                .frame(height: 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(LAMPressableStyle(scale: 0.94))
        .disabled(!fits)
        .opacity(fits ? 1 : 0.3)
        .accessibilityLabel(String(localized: "Окно \(tokens / 1024) тысяч токенов"))
        .accessibilityValue(fits ? "" : String(localized: "Не помещается в память устройства"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Shown only when the device cannot take the largest window.
    private var safeNote: String? {
        let lowest = variant.contextOptions.first ?? ModelCatalog.defaultContextTokens
        let cap = variant.contextOptions.last ?? variant.maxContextTokens
        let safeMax = variant.maxSafeContextTokens(physicalMemory: physicalMemory)

        guard variant.fitsInMemory(contextTokens: lowest, physicalMemory: physicalMemory) else {
            return String(localized: "Не помещается в память устройства")
        }
        guard safeMax < cap else { return nil }
        return String(localized: "до \(Self.tokenLabel(safeMax)) на этом устройстве")
    }

    private func selectContext(_ tokens: Int) {
        guard draft.contextTokens != tokens,
            variant.fitsInMemory(contextTokens: tokens, physicalMemory: physicalMemory)
        else { return }
        draft.contextTokens = tokens
        draft.maxTokens = min(draft.maxTokens, GenerationSettings.maxOutputTokens(for: tokens))
    }

    // MARK: - Compression

    private var compressionRow: some View {
        let full = variant.geometry.kvCacheBytes(contextTokens: draft.contextTokens)
        let compressed = variant.geometry.compressedKVCacheBytes(contextTokens: draft.contextTokens)

        return GenerationRow {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    GenerationLabel(
                        title: String(localized: "Сжимать длинный контекст"),
                        help: SettingsHelp(
                            title: String(localized: "Сжатие KV-кэша"),
                            text: String(
                                localized:
                                    "Когда диалог длиннее 4K токенов, кэш внимания сжимается примерно в 2,7 раза (TurboQuant). Короткие чаты работают как раньше; в длинных ответ печатается немного медленнее. Качество почти не меняется."
                            )
                        )
                    )

                    if draft.compressLongContext, compressed < full {
                        Text(
                            String(
                                localized:
                                    "На полном окне KV-кэш ≈ \(ByteSizeFormatter.label(compressed)) вместо \(ByteSizeFormatter.label(full))."
                            )
                        )
                        .font(LAMFont.mono(11))
                        .foregroundStyle(LAMColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)

                Toggle("", isOn: $draft.compressLongContext)
                    .labelsHidden()
                    .tint(LAMColor.accent)
                    .accessibilityLabel(String(localized: "Сжимать длинный контекст"))
            }
        }
    }

    // MARK: - Answer length

    private var answerRow: some View {
        let limit = GenerationSettings.maxOutputTokens(for: draft.contextTokens)

        return GenerationRow {
            HStack(spacing: 12) {
                GenerationLabel(
                    title: String(localized: "Максимум ответа"),
                    help: SettingsHelp(
                        title: String(localized: "Максимум ответа"),
                        text: String(
                            localized:
                                "Введите число или выберите пресет. Доступно всё окно контекста; промпт и ответ делят его, и ответ может закончиться раньше."
                        )
                    )
                )

                Spacer(minLength: 8)

                GenerationTokenField(value: $draft.maxTokens, range: 128...limit)
            }
        }
    }

    // MARK: - Formatting

    static func tokenLabel(_ tokens: Int) -> String {
        if tokens >= 1_048_576 { return "1M" }
        if tokens >= 1024, tokens % 1024 == 0 { return "\(tokens / 1024)K" }
        return tokens.formatted()
    }
}
