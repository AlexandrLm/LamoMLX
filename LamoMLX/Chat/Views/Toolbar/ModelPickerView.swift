import Foundation
import SwiftUI

/// Checkpoint switcher for the chat toolbar. Only installed variants appear,
/// and the system model when it is ready: choosing a model never starts a download. Missing checkpoints are managed
/// in Settings → Models, which the footer opens directly. A compact live
/// metrics summary at the top opens the full dashboard.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onOpenSettings: () -> Void
    let onOpenMetrics: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sampler = MetricsSampler()

    /// The row that was just chosen. The check mark moves to it at once, without
    /// waiting for the switch to finish, and the sheet closes a moment later, so
    /// the choice is seen instead of vanishing with the sheet.
    @State private var chosenID: String?
    @State private var searchQuery = ""

    /// A family with its downloaded variants that survived the search.
    private struct FamilySection: Identifiable {
        let family: ModelFamily
        let variants: [ModelVariant]
        var id: ModelFamily.ID { family.id }
    }

    private enum Layout {
        /// Search appears only when the installed list is long enough to scan.
        static let searchThreshold = 3
        static let contentMaxWidth: CGFloat = 560
    }

    var body: some View {
        let installed = installedVariants
        let sections = sections(from: installed)
        let warnings = warnings(for: installed)
        let sample = sampler.sample
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        NavigationStack {
            Group {
                if installed.isEmpty {
                    emptyState
                } else {
                    installedList(
                        sections,
                        installed: installed,
                        warnings: warnings,
                        sample: sample,
                        phase: phase
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background.ignoresSafeArea())
            .navigationTitle(String(localized: "Модель"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .pickerSearch(
                text: $searchQuery,
                isEnabled: installed.count > Layout.searchThreshold || !searchQuery.isEmpty
            )
            .sheetCloseToolbar()
            .task {
                library.refresh()
            }
            .onAppear {
                sampler.start(model: model)
            }
            .onDisappear {
                sampler.stop()
            }
            .onChange(of: scenePhase) { _, newPhase in
                sampler.setActive(newPhase == .active)
            }
            .onChange(of: model.isGenerating) {
                sampler.modelStateChanged()
            }
            .onChange(of: model.isReady) {
                sampler.modelStateChanged()
            }
        }
        .sensoryFeedback(.selection, trigger: chosenID)
        .pickerSheetChrome()
        #if os(macOS)
            .frame(width: 500, height: 560)
        #endif
    }

    // MARK: - Data

    /// Everything that can answer right now, in catalog order. Read once per body pass; every
    /// other derived value takes this array instead of asking the library again.
    private var installedVariants: [ModelVariant] {
        (ModelCatalog.variants + [.system]).filter { library.isDownloaded($0) }
    }

    private static let families = ModelCatalog.families + [ModelCatalog.systemFamily]

    /// Families that still have matches, the active family first. Inside a
    /// family the catalog order stays, so precisions do not jump around.
    private func sections(from installed: [ModelVariant]) -> [FamilySection] {
        let tokens = Self.searchTokens(searchQuery)
        let matching = tokens.isEmpty
            ? installed
            : installed.filter { Self.matches($0, tokens: tokens) }
        let byFamily = Dictionary(grouping: matching, by: \.familyID)

        let all = Self.families.compactMap { family -> FamilySection? in
            guard let variants = byFamily[family.id] else { return nil }
            return FamilySection(family: family, variants: variants)
        }
        let activeFamilyID = model.variant.familyID
        return all.filter { $0.id == activeFamilyID } + all.filter { $0.id != activeFamilyID }
    }

    // MARK: - Search

    /// Lowercased, diacritic-folded text of everything a row shows plus the
    /// usual spellings of precision ("8-bit", "8bit"). Built once per launch:
    /// the catalog is static, so typing only scans prepared strings.
    private static let searchIndex: [String: String] = {
        var index: [String: String] = [:]
        for family in families {
            for variant in family.variants {
                let fields = [
                    family.title, family.author, family.tagline,
                    family.capability, family.context, family.parameters,
                    variant.title, variant.shortTitle, variant.note,
                    variant.approximateSize,
                    "\(variant.bits)-bit", "\(variant.bits)bit",
                    variant.isOptiQ ? "optiq" : "",
                    variant.supportsImages ? "vision vl" : "",
                ]
                index[variant.id] = ModelPickerView.normalize(fields.joined(separator: " "))
            }
        }
        return index
    }()

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    /// Every word of the query must match somewhere, so "lfm 8" narrows to
    /// the 8-bit LFM3 instead of everything that mentions either word.
    private static func searchTokens(_ query: String) -> [String] {
        normalize(query)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private static func matches(_ variant: ModelVariant, tokens: [String]) -> Bool {
        guard let haystack = searchIndex[variant.id] else { return false }
        return tokens.allSatisfy { haystack.contains($0) }
    }

    // MARK: - Installed

    private func installedList(
        _ sections: [FamilySection],
        installed: [ModelVariant],
        warnings: [String: String],
        sample: MetricsSample,
        phase: ModelPhaseStyle
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LAMSpace.cards) {
                if sampler.hasReading {
                    MetricsSummaryCard(
                        phase: phase,
                        context: sampler.context,
                        stats: sampler.stats,
                        sample: sample,
                        liveSpeed: sampler.liveSpeed,
                        onTap: openMetrics
                    )
                }

                if !canSelect {
                    LAMBanner(
                        role: .info,
                        message: String(
                            localized: "Переключение недоступно, пока модель занята или генерирует ответ."
                        ),
                        icon: "hourglass"
                    )
                    .transition(.opacity)
                }

                if sections.isEmpty {
                    searchEmptyState
                } else {
                    ForEach(sections) { section in
                        familySection(section, warnings: warnings)
                    }
                }

                footer(installed: installed)
            }
            .lamAnimation(LAMMotion.move, value: canSelect)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: Layout.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    /// One card per family: the model on top, its downloaded precisions as tiles.
    private func familySection(_ section: FamilySection, warnings: [String: String]) -> some View {
        let family = section.family
        let isActive = section.variants.contains { $0.id == activeID }
        let isSingle = section.variants.count == 1 || typeSize.isAccessibilitySize
        let warned = section.variants.filter { warnings[$0.id] != nil }

        return VStack(alignment: .leading, spacing: 14) {
            ModelFamilyLockup(
                family: family,
                detail: family.isSystem
                    ? family.capability : "\(family.context) · \(family.capability)",
                presence: isActive ? .inUse : .downloaded,
                avatarSide: 40
            )
            .accessibilityAddTraits(.isHeader)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: isSingle ? 1 : 2),
                spacing: 8
            ) {
                ForEach(section.variants) { variant in
                    tile(variant, showsNote: isSingle, warning: warnings[variant.id])
                }
            }

            ForEach(warned) { variant in
                LAMBanner(
                    role: .warning,
                    message: "\(variant.shortTitle): \(warnings[variant.id] ?? "")",
                    style: .inline
                )
            }
        }
        .padding(LAMSpace.card)
        .lamSurface(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous),
            fill: LAMColor.surface,
            border: isActive ? LAMColor.accent : LAMColor.border,
            borderWidth: isActive ? LAMStroke.selected : LAMStroke.hairline
        )
        .lamAnimation(LAMMotion.move, value: isActive)
    }

    private func tile(_ variant: ModelVariant, showsNote: Bool, warning: String?) -> some View {
        let isActive = variant.id == activeID
        // While a switch is in flight every other tile is inert, so a second
        // tap cannot queue another reload.
        let isDimmed = !isActive && (!canSelect || chosenID != nil)

        return Button {
            select(variant)
        } label: {
            // The label holds only plain values, so SwiftUI skips its body
            // when a keystroke in search leaves this tile unchanged.
            ModelPickerTile(
                variant: variant,
                isActive: isActive,
                showsNote: showsNote,
                hasWarning: warning != nil
            )
        }
        .buttonStyle(.lamIcon)
        // The active tile is not disabled: a tap on it simply closes the sheet.
        .disabled(isDimmed)
        .opacity(isDimmed ? LAMOpacity.disabled : 1)
        .lamAnimation(LAMMotion.move, value: isActive)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(for: variant, isActive: isActive, warning: warning))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityHint(isActive ? "" : String(localized: "Выбрать эту модель"))
    }

    private var searchEmptyState: some View {
        CardSurface {
            EmptyStateCard(
                icon: "magnifyingglass",
                title: String(localized: "Ничего не найдено"),
                message: String(localized: "Попробуйте другой запрос."),
                size: .compact
            ) {
                Button(String(localized: "Очистить поиск")) {
                    searchQuery = ""
                }
                .buttonStyle(LAMSecondaryButtonStyle())
            }
        }
    }

    /// Storage summary and the way to the full library: the picker only
    /// switches, so the next step for a missing model is always one tap away.
    private func footer(installed: [ModelVariant]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSurface {
                Button {
                    openLibrary()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down")
                            .font(LAMFont.icon(.medium))
                            .foregroundStyle(LAMColor.textSecondary)
                            .frame(width: 18)

                        Text(String(localized: "Библиотека моделей"))
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)

                        Spacer(minLength: 8)

                        LAMDisclosureIndicator()
                    }
                    .padding(.horizontal, LAMSpace.card)
                    .padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.lamRow)
            }

            Text(storageSummary(installed))
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
    }

    private func storageSummary(_ installed: [ModelVariant]) -> String {
        let downloaded = installed.filter { !$0.isSystem }
        let base = String(
            localized: "Скачано \(downloaded.count) из \(ModelCatalog.variants.count)"
        )
        let bytes = downloaded.reduce(0) { $0 + $1.weightsBytes }
        guard bytes > 0 else { return base }
        return "\(base) · \(ByteSizeFormatter.approximate(bytes))"
    }

    // MARK: - Warnings

    /// Warnings for every installed variant, computed once per body pass:
    /// physical memory and the context preset are the same for all rows.
    private func warnings(for installed: [ModelVariant]) -> [String: String] {
        let physicalMemory = Int(ProcessInfo.processInfo.physicalMemory)
        let preset = model.settings.contextTokens
        var warnings: [String: String] = [:]
        for variant in installed {
            if variant.isSystem {
                if !SystemModel.speaksInterfaceLanguage {
                    warnings[variant.id] = String(localized: "не поддерживает язык интерфейса")
                }
            } else if let warning = memoryWarning(
                for: variant, preset: preset, physicalMemory: physicalMemory
            ) {
                warnings[variant.id] = warning
            }
        }
        return warnings
    }

    /// Memory the checkpoint needs at the context it will actually use after
    /// the switch. The settings budget clamps the preset to a safe one first,
    /// so this warning only appears when no safe context fits the device.
    private func memoryWarning(
        for variant: ModelVariant,
        preset: Int,
        physicalMemory: Int
    ) -> String? {
        let context = variant.clampedContextTokens(preset, physicalMemory: physicalMemory)
        guard !variant.fitsInMemory(contextTokens: context, physicalMemory: physicalMemory)
        else { return nil }

        let required = GenerationMemoryBudget.requiredBytes(
            weightsBytes: variant.weightsBytes,
            geometry: variant.geometry,
            contextTokens: context
        )
        return String(
            localized: "Нужно ≈ \(ByteSizeFormatter.label(required)) — может не хватить памяти"
        )
    }

    // MARK: - Empty

    private var emptyState: some View {
        EmptyStateCard(
            icon: "shippingbox",
            title: String(localized: "Нет скачанных моделей"),
            message: String(
                localized: "Загрузите чекпойнт в настройках — после этого он появится здесь."
            )
        ) {
            Button(String(localized: "Открыть настройки")) {
                openLibrary()
            }
            .buttonStyle(LAMPrimaryButtonStyle())
        }
    }

    // MARK: - Actions

    private var activeID: String {
        chosenID ?? model.variant.id
    }

    private var canSelect: Bool {
        !model.isBusy && !model.isGenerating
    }

    private func openLibrary() {
        dismiss()
        onOpenSettings()
    }

    private func openMetrics() {
        dismiss()
        onOpenMetrics()
    }

    private func select(_ variant: ModelVariant) {
        if variant.id == model.variant.id {
            dismiss()
            return
        }
        // A repeated tap while the switch is in progress does nothing.
        guard canSelect, chosenID == nil else { return }

        withLAMAnimation(LAMMotion.move) {
            chosenID = variant.id
        }

        Task {
            await model.activateVariant(variant)
        }
        // The sheet closes a little later, so the choice has time to show.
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
        let state =
            isActive
            ? String(localized: "активна")
            : variant.isSystem ? String(localized: "готова") : String(localized: "скачана")
        let base = String(
            localized: "\(variant.title), \(variant.approximateSize), \(state)"
        )
        guard let warning else { return base }
        return "\(base), \(warning)"
    }
}

// MARK: - Tile

/// One downloaded precision of a family. Holds plain values only, so the tile is
/// re-rendered only when its own variant, state or warning changes.
private struct ModelPickerTile: View {
    let variant: ModelVariant
    let isActive: Bool
    /// A tile as wide as the card has room for what the precision is good for.
    let showsNote: Bool
    let hasWarning: Bool

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.shortTitle)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(isActive ? LAMColor.onSignal : LAMColor.textPrimary)

                Text(detail)
                    .font(LAMFont.caption)
                    .foregroundStyle(
                        isActive ? LAMColor.onSignal.opacity(0.7) : LAMColor.textSecondary)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)

            if isActive {
                Image(systemName: "checkmark")
                    .font(LAMFont.icon(.medium, .semibold))
                    .foregroundStyle(LAMColor.onSignal)
            } else if hasWarning {
                Image(systemName: "exclamationmark.triangle")
                    .font(LAMFont.icon(.regular))
                    .foregroundStyle(LAMColor.warning)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .lamSurface(
            shape,
            fill: isActive ? LAMColor.signal : LAMColor.surfaceMuted,
            border: isActive ? nil : LAMColor.border
        )
        .contentShape(shape)
    }

    private var detail: String {
        guard !variant.isSystem else { return variant.note }
        let size = ByteSizeFormatter.file(variant.weightsBytes)
        return showsNote ? "\(size) · \(variant.note)" : size
    }
}

// MARK: - Sheet chrome

private extension View {
    /// Native search field: Cancel, keyboard handling and ⌘F come for free.
    /// The field is kept out of short lists where it would only take space.
    @ViewBuilder
    func pickerSearch(text: Binding<String>, isEnabled: Bool) -> some View {
        if isEnabled {
            #if os(iOS)
                searchable(
                    text: text,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(String(localized: "Поиск по моделям…"))
                )
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            #else
                searchable(text: text, prompt: Text(String(localized: "Поиск по моделям…")))
                    .autocorrectionDisabled()
            #endif
        } else {
            self
        }
    }

    /// A short list fits in half of the screen, a long one expands.
    @ViewBuilder
    func pickerSheetChrome() -> some View {
        #if os(iOS)
            presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        #else
            self
        #endif
    }
}

#if DEBUG
    #Preview("Выбор модели") {
        ModelPickerView(
            model: .preview(),
            library: .preview(
                downloaded: Set(
                    ModelCatalog.families.prefix(4).flatMap { $0.variants.prefix(2) }.map(\.id)
                )
            ),
            onOpenSettings: {},
            onOpenMetrics: {}
        )
    }

    #Preview("Нет моделей") {
        ModelPickerView(
            model: .preview(),
            library: .preview(downloaded: []),
            onOpenSettings: {},
            onOpenMetrics: {}
        )
    }
#endif
