import Foundation
import SwiftUI

/// Checkpoint switcher for the chat toolbar. Only installed variants appear:
/// choosing a model never starts a download. Missing checkpoints are managed
/// in Settings → Models, which the footer opens directly. A compact live
/// metrics summary at the top opens the full dashboard.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onOpenSettings: () -> Void
    let onOpenMetrics: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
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
        let warnings = memoryWarnings(for: installed)
        // Only the very first pass, before `start` publishes, reads the
        // transcript here; every later pass takes the sampler's copy.
        let stats = sampler.stats ?? ConversationStats(
            messages: model.messages,
            systemPrompt: model.settings.effectiveSystemPrompt,
            contextLimit: model.settings.contextTokens,
            geometry: model.variant.geometry,
            kvCompressed: model.variant.usesKVCompression(model.settings)
        )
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
                        stats: stats,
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

    /// Downloaded checkpoints in catalog order. Read once per body pass; every
    /// other derived value takes this array instead of asking the library again.
    private var installedVariants: [ModelVariant] {
        ModelCatalog.variants.filter { library.isDownloaded($0) }
    }

    /// Families that still have matches, the active family first. Inside a
    /// family the catalog order stays, so precisions do not jump around.
    private func sections(from installed: [ModelVariant]) -> [FamilySection] {
        let tokens = Self.searchTokens(searchQuery)
        let matching = tokens.isEmpty
            ? installed
            : installed.filter { Self.matches($0, tokens: tokens) }
        let byFamily = Dictionary(grouping: matching, by: \.familyID)

        let all = ModelCatalog.families.compactMap { family -> FamilySection? in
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
        for family in ModelCatalog.families {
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
        stats: ConversationStats,
        sample: MetricsSample,
        phase: ModelPhaseStyle
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MetricsSummaryCard(
                    phase: phase,
                    stats: stats,
                    sample: sample,
                    liveSpeed: sampler.liveSpeed,
                    isGenerating: model.isGenerating,
                    onTap: openMetrics
                )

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
            .lamAnimation(.snappy(duration: 0.22), value: canSelect)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: Layout.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    private func familySection(_ section: FamilySection, warnings: [String: String]) -> some View {
        let family = section.family

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // The publisher avatar matches the library tiles in Settings,
                // so the same model is recognisable on both screens.
                HFAvatarBadge(author: family.author, side: 18)

                Text(family.title)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(verbatim: "\(family.context) · \(family.capability)")
                    .font(LAMFont.micro(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            CardSurface {
                VStack(spacing: 0) {
                    ForEach(Array(section.variants.enumerated()), id: \.element.id) {
                        index, variant in
                        if index > 0 {
                            LAMDivider()
                                .padding(.leading, ModelPickerRow.textInset)
                        }

                        row(variant, warning: warnings[variant.id])
                    }
                }
            }
        }
    }

    private func row(_ variant: ModelVariant, warning: String?) -> some View {
        let isActive = variant.id == activeID
        // While a switch is in flight every other row is inert, so a second
        // tap cannot queue another reload.
        let isDimmed = !isActive && (!canSelect || chosenID != nil)

        return Button {
            select(variant)
        } label: {
            // The label holds only plain values, so SwiftUI skips its body
            // when a keystroke in search leaves this row unchanged.
            ModelPickerRow(variant: variant, isActive: isActive, warning: warning)
        }
        .buttonStyle(LAMPressableStyle(highlight: LAMColor.textPrimary.opacity(0.06)))
        // The active row is not disabled: a tap on it simply closes the sheet.
        .disabled(isDimmed)
        .opacity(isDimmed ? 0.45 : 1)
        .lamAnimation(.snappy(duration: 0.22), value: isActive)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(for: variant, isActive: isActive, warning: warning))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityHint(isActive ? "" : String(localized: "Выбрать эту модель"))
    }

    private var searchEmptyState: some View {
        CardSurface {
            emptyMessage(
                icon: "magnifyingglass",
                title: String(localized: "Ничего не найдено"),
                message: String(localized: "Попробуйте другой запрос.")
            ) {
                Button(String(localized: "Очистить поиск")) {
                    searchQuery = ""
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    /// Storage summary and the way to the full library: the picker only
    /// switches, so the next step for a missing model is always one tap away.
    private func footer(installed: [ModelVariant]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(storageSummary(installed))
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 4)

            CardSurface {
                Button {
                    openLibrary()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(LAMColor.accent)
                            .frame(width: ModelPickerRow.indicatorSize)

                        Text(String(localized: "Библиотека моделей"))
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textPrimary)

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .padding(.horizontal, ModelPickerRow.horizontalPadding)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LAMPressableStyle(highlight: LAMColor.textPrimary.opacity(0.06)))
            }
        }
        .padding(.top, 4)
    }

    private func storageSummary(_ installed: [ModelVariant]) -> String {
        let base = String(
            localized: "Скачано \(installed.count) из \(ModelCatalog.variants.count)"
        )
        let bytes = installed.reduce(0) { $0 + $1.weightsBytes }
        guard bytes > 0 else { return base }
        return "\(base) · ≈ \(ByteSizeFormatter.label(bytes))"
    }

    // MARK: - Memory estimate

    /// Warnings for every installed variant, computed once per body pass:
    /// physical memory and the context preset are the same for all rows.
    private func memoryWarnings(for installed: [ModelVariant]) -> [String: String] {
        let physicalMemory = Int(ProcessInfo.processInfo.physicalMemory)
        let preset = model.settings.contextTokens
        var warnings: [String: String] = [:]
        for variant in installed {
            if let warning = memoryWarning(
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
        emptyMessage(
            icon: "shippingbox",
            title: String(localized: "Нет скачанных моделей"),
            message: String(
                localized: "Загрузите чекпойнт в настройках — после этого он появится здесь."
            )
        ) {
            Button(String(localized: "Открыть настройки")) {
                openLibrary()
            }
            .buttonStyle(LAMPrimaryButtonStyle(compact: true))
        }
        .padding(.horizontal, 32)
    }

    /// Icon, title, one line and the action right under it. Tighter than
    /// `EmptyStateCard`, whose compact preset reserves list-height space.
    private func emptyMessage(
        icon: String,
        title: String,
        message: String,
        @ViewBuilder action: () -> some View
    ) -> some View {
        VStack(spacing: 14) {
            LAMIconTile(systemName: icon, side: 44)

            VStack(spacing: 5) {
                Text(title)
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(message)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            action()
                .padding(.top, 2)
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

        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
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
        let state = isActive ? String(localized: "активна") : String(localized: "скачана")
        let base = String(
            localized: "\(variant.title), \(variant.approximateSize), \(state)"
        )
        guard let warning else { return base }
        return "\(base), \(warning)"
    }
}

// MARK: - Row

/// One checkpoint inside a family card. Holds plain values only, so the row
/// is re-rendered only when its own variant, state or warning changes.
private struct ModelPickerRow: View {
    let variant: ModelVariant
    let isActive: Bool
    let warning: String?

    static let horizontalPadding: CGFloat = 14
    static let indicatorSize: CGFloat = 18
    static let spacing: CGFloat = 10
    /// Divider inset: under the text, not under the indicator.
    static let textInset = horizontalPadding + indicatorSize + spacing

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: Self.spacing) {
            indicator

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(variant.shortTitle)
                        .font(LAMFont.label(13.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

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

                Text(verbatim: "\(variant.note) · \(variant.approximateSize)")
                    .font(LAMFont.micro(10.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(LAMFont.micro(10))
                        .foregroundStyle(LAMColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .background(isActive ? LAMColor.wash(LAMColor.accent, 0.07) : Color.clear)
        .contentShape(Rectangle())
    }

    /// Radio-style mark: a leading slot is found faster than a trailing
    /// checkmark in a wide sheet. Lime `signal` barely shows on a white card,
    /// so the fill is `accent` and the check contrasts with it.
    private var indicator: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(LAMColor.accent)

                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(colorScheme == .dark ? LAMColor.onSignal : Color.white)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            } else {
                Circle()
                    .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
            }
        }
        .frame(width: Self.indicatorSize, height: Self.indicatorSize)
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

    /// A short list fits in half of the screen, a long one expands. On iOS 26 the
    /// sheet stays glass; only older systems get a solid background.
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
