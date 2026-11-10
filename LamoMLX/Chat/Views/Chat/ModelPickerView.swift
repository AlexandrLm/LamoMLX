import SwiftUI

/// Checkpoint switcher for the chat toolbar. Only installed variants appear:
/// choosing a model never starts a download. Missing checkpoints are managed
/// in Settings → Models.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Строка, которую только что выбрали. Галочка переезжает на неё сразу,
    /// не дожидаясь окончания переключения, и лист закрывается через мгновение:
    /// выбор виден, а не исчезает вместе с листом.
    @State private var chosenID: AnyHashable?

    /// Семейство вместе с уже отфильтрованными скачанными вариантами —
    /// считается один раз за проход body, а не на каждую секцию.
    private struct InstalledFamily: Identifiable {
        let family: ModelFamily
        let variants: [ModelVariant]
        let containsActive: Bool
        var id: ModelFamily.ID { family.id }
    }

    private enum Layout {
        static let indicatorSize: CGFloat = 16
        static let rowHorizontalPadding: CGFloat = 13
        static let rowSpacing: CGFloat = 10
        /// Отступ разделителя: ровно под текст, а не под индикатор.
        static let dividerInset = rowHorizontalPadding + indicatorSize + rowSpacing
    }

    /// Семейство с активной моделью идёт первым: оно нужнее всего.
    private var installedFamilies: [InstalledFamily] {
        let all = ModelCatalog.families.compactMap { family -> InstalledFamily? in
            let variants = family.variants.filter { library.isDownloaded($0) }
            guard !variants.isEmpty else { return nil }
            return InstalledFamily(
                family: family,
                variants: variants,
                containsActive: variants.contains { $0.id == model.variant.id }
            )
        }
        return all.filter(\.containsActive) + all.filter { !$0.containsActive }
    }

    private var activeID: AnyHashable {
        chosenID ?? AnyHashable(model.variant.id)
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
        .sensoryFeedback(.selection, trigger: chosenID)
        .pickerSheetChrome()
        #if os(macOS)
            .frame(width: 500, height: 560)
        #endif
    }

    // MARK: - Installed

    private func installedList(_ families: [InstalledFamily]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(headerHint)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .lamAnimation(.default, value: canSelect)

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
                    .font(LAMFont.micro(9.5))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)

                Spacer(minLength: 8)

                Text("\(item.variants.count) / \(family.variants.count)")
                    .font(LAMFont.micro(10))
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
        let isActive = AnyHashable(variant.id) == activeID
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
                        .font(LAMFont.micro(10))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if isActive {
                    LAMTag(text: String(localized: "Активна"))
                        .fixedSize()
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.horizontal, Layout.rowHorizontalPadding)
            .padding(.vertical, 11)
            .background(isActive ? LAMColor.textPrimary.opacity(0.04) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
        // Активная строка не блокируется, чтобы не тускнеть: тап по ней просто закрывает лист.
        .disabled(isDimmed)
        .opacity(isDimmed ? 0.45 : 1)
        .lamAnimation(.snappy(duration: 0.22), value: isActive)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(for: variant, isActive: isActive))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityHint(isActive ? "" : String(localized: "Выбрать эту модель"))
    }

    /// Выбранная модель отмечена галочкой. Лаймовый `signal` на белой карточке
    /// почти не виден, поэтому заливка берётся из `accent`, а галочка
    /// подбирается под него: чёрная на лайме, белая на тёмно-зелёном.
    @ViewBuilder
    private func indicator(isActive: Bool) -> some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(LAMColor.accent)

                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(colorScheme == .dark ? LAMColor.onSignal : Color.white)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            } else {
                Circle()
                    .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
            }
        }
        .frame(width: Layout.indicatorSize, height: Layout.indicatorSize)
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
        // Повторный тап, пока переключение уже началось, ничего не делает.
        guard canSelect, chosenID == nil else { return }

        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            chosenID = AnyHashable(variant.id)
        }

        Task {
            await model.activateVariant(variant)
        }
        // Лист закрывается чуть позже, чтобы выбор успел показаться.
        Task {
            try? await Task.sleep(for: .milliseconds(240))
            dismiss()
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

// MARK: - Row style

/// Строка подсвечивается, пока её нажимают: у `.plain` отклика нет совсем.
private struct PickerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(LAMColor.textPrimary.opacity(configuration.isPressed ? 0.06 : 0))
            .lamAnimation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Sheet chrome

private extension View {
    /// Короткий список умещается в половину экрана, длинный раскрывается. На
    /// iOS 26 лист остаётся стеклянным; сплошной фон только у старых систем.
    @ViewBuilder
    func pickerSheetChrome() -> some View {
        #if os(iOS)
            if #available(iOS 26.0, *) {
                presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            } else {
                presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(LAMColor.background)
            }
        #else
            self
        #endif
    }
}

#Preview("Выбор модели") {
    ModelPickerView(model: .preview(), library: ModelLibrary()) {}
        .frame(width: 500, height: 560)
}