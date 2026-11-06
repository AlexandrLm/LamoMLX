import SwiftUI

/// Checkpoint switcher for the chat toolbar. Only installed variants appear:
/// choosing a model never starts a download. Missing checkpoints are managed
/// in Settings → Models.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// Семейство вместе с уже отфильтрованными скачанными вариантами —
    /// считается один раз за проход body, а не на каждую секцию.
    private struct InstalledFamily: Identifiable {
        let family: ModelFamily
        let variants: [ModelVariant]
        var id: ModelFamily.ID { family.id }
    }

    private enum Layout {
        static let indicatorSize: CGFloat = 16
        static let rowHorizontalPadding: CGFloat = 13
        static let rowSpacing: CGFloat = 10
        /// Отступ разделителя: ровно под текст, а не под индикатор.
        static let dividerInset = rowHorizontalPadding + indicatorSize + rowSpacing
    }

    private var installedFamilies: [InstalledFamily] {
        ModelCatalog.families.compactMap { family in
            let variants = family.variants.filter { library.isDownloaded($0) }
            return variants.isEmpty ? nil : InstalledFamily(family: family, variants: variants)
        }
    }

    var body: some View {
        let families = installedFamilies

        NavigationStack {
            Group {
                if families.isEmpty {
                    emptyState
                } else {
                    installedList(families)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background.ignoresSafeArea())
            .navigationTitle(String(localized: "Модель"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .sheetCloseToolbar()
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

    private func installedList(_ families: [InstalledFamily]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(headerHint)
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .animation(.default, value: canSelect)

                ForEach(families) { item in
                    familySection(item)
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

    private var headerHint: String {
        canSelect
            ? String(localized: "Только скачанные модели. Переключение сохраняет диалог.")
            : String(localized: "Переключение недоступно, пока модель занята или генерирует ответ.")
    }

    private func familySection(_ item: InstalledFamily) -> some View {
        let family = item.family

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CardSectionLabel(title: family.title)

                Text(family.capability)
                    .font(LAMFont.micro(8.5))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)

                Spacer(minLength: 8)

                Text("\(item.variants.count) / \(family.variants.count)")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.horizontal, 4)

            CardSurface {
                VStack(spacing: 0) {
                    ForEach(Array(item.variants.enumerated()), id: \.element.id) {
                        index, variant in
                        if index > 0 {
                            LAMDivider()
                                .padding(.leading, Layout.dividerInset)
                        }

                        variantRow(variant)
                    }
                }
            }
        }
    }

    private func variantRow(_ variant: ModelVariant) -> some View {
        let isActive = variant.id == model.variant.id
        let isDimmed = !isActive && !canSelect

        return Button {
            select(variant)
        } label: {
            HStack(alignment: .top, spacing: Layout.rowSpacing) {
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
                        .lineLimit(2)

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
            .padding(.horizontal, Layout.rowHorizontalPadding)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Активная строка не блокируется, чтобы не тускнеть: тап по ней просто закрывает лист.
        .disabled(isDimmed)
        .opacity(isDimmed ? 0.45 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(for: variant, isActive: isActive))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityHint(isActive ? "" : String(localized: "Выбрать эту модель"))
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
            .frame(width: Layout.indicatorSize, height: Layout.indicatorSize)
        } else {
            Circle()
                .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
                .frame(width: Layout.indicatorSize, height: Layout.indicatorSize)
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
                dismiss()
                onOpenSettings()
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
        if variant.id == model.variant.id {
            dismiss()
            return
        }
        guard canSelect else { return }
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