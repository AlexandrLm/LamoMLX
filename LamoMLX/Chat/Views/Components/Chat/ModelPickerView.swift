import SwiftUI

/// Checkpoint switcher for the chat toolbar. Only installed variants appear:
/// choosing a model never starts a download. Missing checkpoints are managed
/// in Settings → Models.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var installedFamilies: [ModelFamily] {
        ModelCatalog.families.filter { family in
            family.variants.contains { library.isDownloaded($0) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if installedFamilies.isEmpty {
                    emptyState
                } else {
                    installedList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background.ignoresSafeArea())
            .navigationTitle(String(localized: "Модель"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Готово")) {
                            dismiss()
                        }
                        .font(.system(.footnote, weight: .medium))
                        .tint(LAMColor.textPrimary)
                    }
                }
                .task {
                    library.refresh()
                }
        }
        #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(LAMColor.background)
        #else
            .frame(width: 500, height: 560)
        #endif
    }

    // MARK: - Installed

    private var installedList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(String(localized: "Только скачанные модели. Переключение сохраняет диалог."))
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)

                ForEach(installedFamilies) { family in
                    familySection(family)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func familySection(_ family: ModelFamily) -> some View {
        let variants = family.variants.filter { library.isDownloaded($0) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CardSectionLabel(title: family.title)

                Text(family.capability)
                    .font(LAMFont.micro(8.5))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)

                Spacer(minLength: 8)

                Text("\(variants.count) / \(family.variants.count)")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.horizontal, 4)

            CardSurface {
                VStack(spacing: 0) {
                    ForEach(Array(variants.enumerated()), id: \.element.id) {
                        index, variant in
                        if index > 0 {
                            LAMDivider()
                                .padding(.leading, 42)
                        }

                        variantRow(variant)
                    }
                }
            }
        }
    }

    private func variantRow(_ variant: ModelVariant) -> some View {
        let isActive = variant.id == model.variant.id

        return Button {
            select(variant)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                indicator(isActive: isActive)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(variant.shortTitle)
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    Text(variant.note)
                        .font(LAMFont.body(11))
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)

                    Text("\(variant.approximateSize) · \(variant.bits)-bit")
                        .font(LAMFont.micro(9))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if isActive {
                    Text(String(localized: "Активна"))
                        .font(LAMFont.micro(8.5))
                        .tracking(0.9)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                        .padding(.top, 3)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isActive || !canSelect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(for: variant, isActive: isActive))
        .accessibilityHint(
            isActive
                ? String(localized: "Уже выбрана")
                : String(localized: "Выбрать эту модель")
        )
    }

    @ViewBuilder
    private func indicator(isActive: Bool) -> some View {
        if isActive {
            ZStack {
                Circle()
                    .fill(LAMColor.signal)

                Circle()
                    .fill(LAMColor.onSignal)
                    .frame(width: 5, height: 5)
            }
            .frame(width: 16, height: 16)
        } else {
            Circle()
                .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
                .frame(width: 16, height: 16)
        }
    }

    // MARK: - Empty

    private var emptyState: some View {
        VStack(spacing: 14) {
            LAMIconTile(systemName: "shippingbox", side: 44)

            VStack(spacing: 5) {
                Text(String(localized: "Нет скачанных моделей"))
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(
                    String(
                        localized: "Загрузите чекпойнт в настройках — после этого он появится здесь."
                    )
                )
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }

            Button(String(localized: "Открыть настройки")) {
                onOpenSettings()
                dismiss()
            }
            .buttonStyle(LAMPrimaryButtonStyle(compact: true))
            .padding(.top, 2)
        }
        .padding(.horizontal, 32)
    }

    // MARK: - Actions

    private var canSelect: Bool {
        !model.isBusy && !model.isGenerating
    }

    private func select(_ variant: ModelVariant) {
        guard canSelect, variant.id != model.variant.id else { return }
        dismiss()
        Task {
            await model.activateVariant(variant)
        }
    }

    private func accessibilityLabel(
        for variant: ModelVariant,
        isActive: Bool
    ) -> String {
        let state = isActive ? String(localized: "активна") : String(localized: "скачана")
        return String(localized: "\(variant.title), \(variant.approximateSize), \(state)")
    }
}

#Preview("Выбор модели") {
    ModelPickerView(model: .preview(), library: ModelLibrary()) {}
        .frame(width: 500, height: 560)
}
