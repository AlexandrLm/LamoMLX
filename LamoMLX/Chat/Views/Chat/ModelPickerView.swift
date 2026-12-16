import Foundation
import SwiftUI

/// Checkpoint switcher for the chat toolbar. Only installed variants appear:
/// choosing a model never starts a download. Missing checkpoints are managed
/// in Settings → Models.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Строка, которую только что выбрали. Галочка переезжает на неё сразу,
    /// не дожидаясь окончания переключения, и лист закрывается через мгновение:
    /// выбор виден, а не исчезает вместе с листом.
    @State private var chosenID: AnyHashable?
    @State private var searchQuery = ""

    /// One downloaded checkpoint with the family it belongs to. The row shows
    /// the family name as the title and the precision as a small badge, so the
    /// model identity is the first thing the eye finds.
    private struct InstalledModel: Identifiable {
        let family: ModelFamily
        let variant: ModelVariant
        var id: String { variant.id }
    }

    private enum Layout {
        static let rowHorizontalPadding: CGFloat = 14
        static let rowSpacing: CGFloat = 10
        static let dividerInset = rowHorizontalPadding
        /// Search appears only when the installed list is long enough to scan.
        static let searchThreshold = 3
    }

    /// Active checkpoint first, then catalog order. Catalog order already
    /// keeps variants of one family next to each other.
    private var installedModels: [InstalledModel] {
        let all = ModelCatalog.families.flatMap { family in
            family.variants
                .filter { library.isDownloaded($0) }
                .map { InstalledModel(family: family, variant: $0) }
        }
        return all.filter { $0.variant.id == model.variant.id }
            + all.filter { $0.variant.id != model.variant.id }
    }

    private func filteredModels(_ models: [InstalledModel]) -> [InstalledModel] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return models }

        return models.filter { item in
            let family = item.family
            let variant = item.variant
            let fields = [
                family.title, family.author, family.tagline,
                family.capability, family.context,
                variant.shortTitle, variant.title, variant.note,
                variant.approximateSize, "\(variant.bits)-bit",
            ]
            return fields.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var activeID: AnyHashable {
        chosenID ?? AnyHashable(model.variant.id)
    }

    var body: some View {
        let allModels = installedModels
        let models = filteredModels(allModels)

        NavigationStack {
            Group {
                if allModels.isEmpty {
                    emptyState
                } else {
                    installedList(models, allModels: allModels)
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

    private func installedList(
        _ models: [InstalledModel],
        allModels: [InstalledModel]
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerBlock(allModels: allModels)

                if models.isEmpty {
                    searchEmptyState
                } else {
                    CardSurface {
                        VStack(spacing: 0) {
                            ForEach(Array(models.enumerated()), id: \.element.id) {
                                index, item in
                                if index > 0 {
                                    LAMDivider()
                                        .padding(.leading, Layout.dividerInset)
                                }

                                modelRow(item)
                            }
                        }
                    }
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

    private func headerBlock(allModels: [InstalledModel]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(storageSummary(allModels))
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 4)

            if !canSelect {
                Text(
                    String(
                        localized: "Переключение недоступно, пока модель занята или генерирует ответ."
                    )
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            }

            if showsSearch(allModels) {
                searchField
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LAMColor.textTertiary)

            TextField(
                String(localized: "Поиск по моделям…"),
                text: $searchQuery
            )
            .textFieldStyle(.plain)
            .font(LAMFont.body(13))
            .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(LAMColor.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Очистить поиск"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .lamSurface(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            fill: LAMColor.surface,
            border: LAMColor.border
        )
    }

    private var searchEmptyState: some View {
        CardSurface {
            VStack(spacing: 12) {
                EmptyStateCard(
                    icon: "magnifyingglass",
                    title: String(localized: "Ничего не найдено"),
                    message: String(localized: "Попробуйте другой запрос."),
                    size: .compact
                )

                Button(String(localized: "Очистить поиск")) {
                    searchQuery = ""
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .padding(.bottom, 18)
            }
        }
    }

    private func storageSummary(_ models: [InstalledModel]) -> String {
        let base = String(
            localized: "Скачано \(models.count) из \(ModelCatalog.variants.count)"
        )
        let bytes = models.reduce(0) { $0 + $1.variant.weightsBytes }
        guard bytes > 0 else { return base }
        return "\(base) · ≈ \(ByteSizeFormatter.label(bytes))"
    }

    private func showsSearch(_ models: [InstalledModel]) -> Bool {
        models.count > Layout.searchThreshold || !searchQuery.isEmpty
    }

    private func modelRow(_ item: InstalledModel) -> some View {
        let family = item.family
        let variant = item.variant
        let isActive = AnyHashable(variant.id) == activeID
        let isSwitching = chosenID != nil
        let isDimmed = !isActive && (!canSelect || isSwitching)
        let warning = memoryWarning(for: variant)

        return Button {
            select(variant)
        } label: {
            HStack(alignment: .center, spacing: Layout.rowSpacing) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(family.title)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        LAMBadge(
                            text: variant.shortTitle,
                            tint: LAMColor.textSecondary,
                            fill: .solid(LAMColor.surfaceMuted),
                            borderTint: .clear,
                            size: .compact,
                            uppercase: false,
                            tracking: 0.2
                        )

                        if variant.isRecommended {
                            LAMBadge(
                                text: String(localized: "Рекомендуем"),
                                tint: LAMColor.accent,
                                fill: .tinted(LAMColor.accent),
                                borderTint: .clear,
                                size: .compact,
                                tracking: 0.3
                            )
                        }
                    }

                    Text(
                        "\(variant.approximateSize) · \(String(localized: "до \(family.context)")) · \(variant.note)"
                    )
                    .font(LAMFont.micro(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                    if let warning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(LAMFont.micro(10))
                            .foregroundStyle(LAMColor.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 1)
                    }
                }

                Spacer(minLength: 4)

                // Empty slot keeps titles aligned when the active check is absent.
                ZStack {
                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(LAMColor.accent)
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }
                .frame(width: 16, height: 16)
            }
            .padding(.horizontal, Layout.rowHorizontalPadding)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .background(isActive ? LAMColor.wash(LAMColor.accent) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            LAMPressableStyle(highlight: LAMColor.textPrimary.opacity(0.06))
        )
        // Активная строка не блокируется, чтобы не тускнеть: тап по ней просто закрывает лист.
        .disabled(isDimmed)
        .opacity(isDimmed ? 0.45 : 1)
        .lamAnimation(.snappy(duration: 0.22), value: isActive)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            accessibilityLabel(for: variant, isActive: isActive, warning: warning)
        )
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityHint(isActive ? "" : String(localized: "Выбрать эту модель"))
    }

    // MARK: - Memory estimate

    /// Memory the checkpoint needs at the context it will actually use after
    /// the switch. The settings budget clamps the preset to a safe one first,
    /// so this warning only appears when no safe context fits the device.
    private func memoryWarning(for variant: ModelVariant) -> String? {
        let physicalMemory = Int(ProcessInfo.processInfo.physicalMemory)
        let context = variant.clampedContextTokens(
            model.settings.contextTokens,
            physicalMemory: physicalMemory
        )
        guard !variant.fitsInMemory(
            contextTokens: context,
            physicalMemory: physicalMemory
        ) else { return nil }

        let required = GenerationMemoryBudget.requiredBytes(
            weightsBytes: variant.weightsBytes,
            geometry: variant.geometry,
            contextTokens: context
        )
        return String(
            localized:
                "Нужно ≈ \(ByteSizeFormatter.label(required)) — может не хватить памяти"
        )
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
        isActive: Bool,
        warning: String?
    ) -> String {
        let state = isActive ? String(localized: "активна") : String(localized: "скачана")
        let base = String(
            localized: "\(variant.title), \(variant.approximateSize), \(state)"
        )
        guard let warning else { return base }
        return "\(base), \(warning)"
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
