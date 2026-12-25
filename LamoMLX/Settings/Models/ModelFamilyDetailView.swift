import SwiftUI

/// Redesigned model-family detail screen: frameless publisher identity over
/// the signature dot field, one unified precision selector card with a live
/// memory bar and single primary action, frameless device metrics, and a
/// clean editorial "About" section directly on the OLED canvas.
///
/// Everything is derived from `ModelFamily`, so new catalog entries work
/// without per-model layout code.
struct ModelFamilyDetailView: View {
    let family: ModelFamily
    let model: ChatModel
    let library: ModelLibrary

    @State private var selectedVariantID: String?
    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        SettingsScreen(title: family.title) {
            VStack(alignment: .leading, spacing: 12) {
                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let variant = downloadingVariant, variant.id != selectedVariant.id {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                heroHeader
                precisionCard
                if !DraftModel.compatible(withFamily: family.id).isEmpty {
                    DraftModelCard(family: family, model: model, library: library)
                }
                metricsStrip
                editorialAbout
            }
            .lamAnimation(LAMMotion.fade, value: downloadingVariant?.id)
            .lamAnimation(LAMMotion.fade, value: model.isBusy)
            .lamAnimation(LAMMotion.fade, value: selectedVariant.id)
        }
        .onAppear {
            if selectedVariantID == nil {
                selectedVariantID = defaultVariant.id
            }
        }
        .confirmationDialog(
            String(localized: "Удалить модель?"),
            isPresented: $showsDeleteConfirmation,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { variant in
            Button(String(localized: "Удалить"), role: .destructive) {
                delete(variant)
            }
            Button(String(localized: "Отмена"), role: .cancel) {
                pendingDeletion = nil
            }
        } message: { variant in
            Text(deleteMessage(for: variant))
        }
        .onChange(of: showsDeleteConfirmation) { _, isPresented in
            if !isPresented {
                pendingDeletion = nil
            }
        }
    }

    // MARK: - Hero

    private var heroHeader: some View {
        ZStack(alignment: .leading) {
            // Signature faint dot grid behind the model identity.
            LAMDotField(spacing: 18, dotDiameter: 1.35)
                .frame(height: 84)
                .opacity(0.65)
                .padding(.horizontal, -16)

            HStack(alignment: .center, spacing: 12) {
                HFAvatarBadge(author: family.author, side: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text(family.title)
                        .font(LAMFont.title)
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    Text(family.tagline)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(2)

                    Text(heroMetaLine)
                        .font(LAMFont.mono)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
        }
    }

    private var heroMetaLine: String {
        var parts = [
            family.author,
            family.parameters,
            family.context,
        ]
        if !family.capability.isEmpty {
            parts.append(family.capability)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Precision selector card

    private var precisionCard: some View {
        let variant = selectedVariant
        let status = library.status(for: variant)
        let isActive = variant.id == model.variant.id
        let isDownloaded = library.isDownloaded(variant)
        let hasCache = library.hasCachedData(variant)
        let physicalMemory = Int(ProcessInfo.processInfo.physicalMemory)
        let context = variant.defaultContextTokens(physicalMemory: physicalMemory)
        let estimatedBytes = variant.estimatedMemoryBytes(contextTokens: context)
        let fits = variant.fitsInMemory(
            contextTokens: variant.contextOptions.first ?? context,
            physicalMemory: physicalMemory
        )
        let memoryShare = min(
            max(Double(estimatedBytes) / Double(max(physicalMemory, 1)), 0.04),
            1.0
        )

        return CardSurface {
            VStack(alignment: .leading, spacing: 12) {
                // Header: selected bit label + note + size + quantization `?`.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(variant.shortTitle)
                        .font(LAMFont.heading)
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(variant.note)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    SettingsInfoButton(
                        help: SettingsHelp(
                            title: String(localized: "Квантование"),
                            text: String(
                                localized:
                                    "Меньше бит — меньше памяти и быстрее загрузка; больше бит — выше точность. Для телефона обычно подходит 4-bit."
                            )
                        )
                    )
                    .alignmentGuide(.firstTextBaseline) { d in
                        d[VerticalAlignment.center] + 3
                    }

                    Spacer(minLength: 6)

                    Text(variant.approximateSize)
                        .font(LAMFont.data)
                        .foregroundStyle(variant.isHeavy ? LAMColor.warning : LAMColor.textSecondary)
                        .monospacedDigit()
                }

                // Segmented precision picker with signature dots.
                segmentedBar
                segmentLegend

                // Live memory meter for the selected quantization.
                VStack(alignment: .leading, spacing: 6) {
                    LAMProgressBar(
                        value: memoryShare,
                        label: String(localized: "Оценка памяти")
                    )

                    HStack(spacing: 6) {
                        LAMSignalDot(
                            color: fits
                                ? (variant.isHeavy ? LAMColor.warning : LAMColor.accent)
                                : LAMColor.danger,
                            diameter: 5,
                            pulses: isActive
                        )

                        Text(
                            fits
                                ? String(
                                    localized:
                                        "Память при \(context / 1024)K: ≈ \(ByteSizeFormatter.label(estimatedBytes)) · помещается"
                                )
                                : String(
                                    localized:
                                        "Память при \(context / 1024)K: ≈ \(ByteSizeFormatter.label(estimatedBytes)) · не помещается"
                                )
                        )
                        .font(LAMFont.mono)
                        .foregroundStyle(fits ? LAMColor.textTertiary : LAMColor.danger)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    }
                }

                // Single contextual primary CTA.
                primaryActionRow(
                    variant: variant,
                    status: status,
                    isActive: isActive,
                    isDownloaded: isDownloaded,
                    hasCache: hasCache
                )

                if model.isGenerating {
                    LAMBanner(
                        role: .info,
                        message: String(
                            localized: "Во время ответа модель не меняется — дождитесь завершения."),
                        icon: "hourglass",
                        style: .inline)
                }
            }
            .padding(16)
        }
    }

    private var segmentedBar: some View {
        LAMSegments(
            items: family.variants.map { variant in
                .init(
                    value: variant.id,
                    title: segmentLabel(for: variant),
                    tint: variant.isHeavy ? LAMColor.warning : LAMColor.textSecondary,
                    mark: segmentMark(for: variant),
                    label: variant.title,
                    state: segmentStatus(for: variant))
            },
            selection: selectedVariant.id
        ) { selectedVariantID = $0 }
    }

    private func segmentMark(for variant: ModelVariant) -> Color? {
        if variant.id == model.variant.id { return LAMColor.accent }
        if library.isDownloaded(variant) { return LAMColor.textSecondary }
        return variant.isRecommended ? LAMColor.accent.opacity(0.7) : nil
    }

    /// Explains the tiny dots that mark non-selected variants.
    private var segmentLegend: some View {
        HStack(spacing: 12) {
            legendDot(LAMColor.accent, String(localized: "Активна"))
            legendDot(LAMColor.textSecondary, String(localized: "Скачана"))
            legendDot(LAMColor.accent.opacity(0.7), String(localized: "Рекомендуем"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)

            Text(label)
                .font(LAMFont.label)
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
        }
    }

    private func segmentStatus(for variant: ModelVariant) -> String {
        var parts: [String] = []
        if variant.id == model.variant.id {
            parts.append(String(localized: "активна"))
        }
        switch library.status(for: variant) {
        case .downloading:
            parts.append(String(localized: "скачивается"))
        case .queued:
            parts.append(String(localized: "в очереди"))
        case .partial:
            parts.append(String(localized: "частично скачано"))
        case .downloaded:
            parts.append(String(localized: "скачано"))
        case .notDownloaded:
            break
        }
        if variant.isRecommended {
            parts.append(String(localized: "Рекомендуем").lowercased())
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func primaryActionRow(
        variant: ModelVariant,
        status: ModelLibrary.ModelState,
        isActive: Bool,
        isDownloaded: Bool,
        hasCache: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if case .downloading(let progress) = status {
                LAMStateCapsule(
                    progress: progress, label: String(localized: "Скачивается \(variant.title)"))
                cancelCircleButton(for: variant)
            } else if case .queued = status {
                LAMStateCapsule(progress: nil, label: "")
                cancelCircleButton(for: variant)
            } else if isActive && (isDownloaded || model.isReady) {
                LAMStateCapsule(isActive: true) {
                    LAMSignalDot(color: LAMColor.accent, diameter: 6, pulses: model.isReady)
                    Text(String(localized: "Активна"))
                }

                if hasCache && interactionEnabled {
                    deleteCircleButton(for: variant)
                }
            } else if isDownloaded {
                Button {
                    select(variant)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(LAMFont.icon(.regular, .regular))
                        Text(String(localized: "Использовать"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LAMPrimaryButtonStyle())
                .disabled(!canSelect(variant))

                if hasCache && interactionEnabled {
                    deleteCircleButton(for: variant)
                }
            } else {
                Button {
                    library.download(variant)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: hasCache ? "arrow.down.circle" : "arrow.down")
                            .font(LAMFont.icon(.regular, .bold))
                        Text(downloadTitle(for: variant, hasCache: hasCache))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LAMPrimaryButtonStyle())
                .disabled(!canStartDownload)

                if hasCache && interactionEnabled {
                    deleteCircleButton(for: variant)
                }
            }
        }
    }

    private func downloadTitle(for variant: ModelVariant, hasCache: Bool) -> String {
        if hasCache {
            return String(localized: "Докачать \(variant.approximateSize)")
        }
        return String(localized: "Скачать · \(variant.approximateSize)")
    }

    private func cancelCircleButton(for variant: ModelVariant) -> some View {
        LAMCircleButton(
            systemName: "xmark",
            label: String(localized: "Отменить загрузку")
        ) {
            library.cancel(.variant(variant.id))
        }
    }

    private func deleteCircleButton(for variant: ModelVariant) -> some View {
        LAMCircleButton(
            systemName: "trash",
            label: String(localized: "Удалить \(variant.title)")
        ) {
            pendingDeletion = variant
            showsDeleteConfirmation = true
        }
    }

    // MARK: - Frameless device metrics

    private var metricsStrip: some View {
        let variant = selectedVariant
        let physicalMemory = Int(ProcessInfo.processInfo.physicalMemory)
        let context = variant.defaultContextTokens(physicalMemory: physicalMemory)
        let safeContext = variant.maxSafeContextTokens(physicalMemory: physicalMemory)
        let profile = NotebookModelProfile.profile(for: variant)
        let budget = NotebookBudget.make(
            variant: variant,
            profile: profile,
            thinking: false,
            prefillTokensPerSecond: PrefillSpeedStore.speed(for: variant.id)
        )

        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionLabel(
                title: String(localized: "На этом устройстве"),
                help: SettingsHelp(
                    title: String(localized: "На этом устройстве"),
                    text: String(
                        localized:
                            "Память — оценка весов и KV-кэша при контексте \(context / 1024)K. Контекст — самое большое безопасное окно. Блокнот — сколько токенов источников помещается в ответ. Фрагменты — предел найденных фрагментов."
                    )
                )
            )

            HStack(spacing: 0) {
                metricCell(
                    ByteSizeFormatter.label(variant.estimatedMemoryBytes(contextTokens: context)),
                    "RAM · \(context / 1024)K"
                )
                verticalDivider
                metricCell(
                    safeContext >= 1_048_576 ? "1M" : "\(safeContext / 1024)K",
                    String(localized: "Контекст")
                )
                verticalDivider
                metricCell(
                    LAMFormat.compactCount(budget.fullModeTokens),
                    String(localized: "Блокнот")
                )
                verticalDivider
                metricCell(
                    "\(profile.maxPassages)",
                    String(localized: "Фрагменты")
                )
            }
            .padding(.vertical, 12)
        }
    }

    private func metricCell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(LAMFont.figure)
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(label)
                .font(LAMFont.micro)
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(LAMColor.border)
            .frame(width: LAMStroke.hairline, height: 24)
    }

    // MARK: - Editorial About (frameless on OLED black)

    private var editorialAbout: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSectionLabel(title: String(localized: "О модели"), showsDivider: false)
                .padding(.bottom, -12)

            Text(family.summary)
                .font(LAMFont.row)
                .foregroundStyle(LAMColor.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            if !family.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(family.highlights, id: \.self) { highlight in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            // Signature lime dot bullet.
                            Circle()
                                .fill(LAMColor.accent)
                                .frame(width: 5, height: 5)
                                .alignmentGuide(.firstTextBaseline) { d in
                                    d[VerticalAlignment.center] + 3
                                }
                                .accessibilityHidden(true)

                            Text(highlight)
                                .font(LAMFont.note)
                                .foregroundStyle(LAMColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if let caveat = family.caveat {
                LAMBanner(role: .warning, message: caveat)
            }

            if !allFacts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(allFacts.enumerated()), id: \.element.id) { index, fact in
                        if index > 0 {
                            LAMDivider()
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(fact.label)
                                .font(LAMFont.note)
                                .foregroundStyle(LAMColor.textTertiary)

                            Spacer(minLength: 8)

                            Text(fact.value)
                                .font(LAMFont.mono)
                                .foregroundStyle(LAMColor.textPrimary)
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 8)
                    }
                }
                .padding(.top, 2)
            }

            ModelReadmeCard(family: family)

            Link(destination: family.hfURL) {
                HStack(spacing: 6) {
                    Text(String(localized: "Карточка на Hugging Face"))
                        .font(LAMFont.label)
                    Image(systemName: "arrow.up.right")
                        .font(LAMFont.icon(.small, .bold))
                }
                .foregroundStyle(LAMColor.link)
            }
            .padding(.top, 2)
            .help(String(localized: "Открыть карточку \(family.title) на Hugging Face"))
            .accessibilityLabel(String(localized: "Открыть \(family.title) на Hugging Face"))
        }
    }

    // MARK: - Facts

    private var allFacts: [ModelFact] {
        var result = family.facts
        let labels = Set(result.map(\.label))
        let specs = [
            ModelFact(label: String(localized: "Параметры"), value: family.parameters),
            ModelFact(label: String(localized: "Контекст"), value: family.context),
            ModelFact(label: String(localized: "Вход"), value: family.capability),
        ]
        for spec in specs where !labels.contains(spec.label) && !spec.value.isEmpty {
            result.append(spec)
        }
        return result
    }

    // MARK: - Helpers & State

    private var defaultVariant: ModelVariant {
        family.variants.first { $0.id == model.variant.id }
            ?? family.variants.first { $0.isRecommended }
            ?? family.variants[0]
    }

    private var selectedVariant: ModelVariant {
        if let id = selectedVariantID,
            let match = family.variants.first(where: { $0.id == id })
        {
            return match
        }
        return defaultVariant
    }

    private func segmentLabel(for variant: ModelVariant) -> String {
        let lower = variant.shortTitle.lowercased()
        if lower.contains("optiq") {
            return "O\(variant.bits)"
        }
        if lower.contains("bf16") {
            return "BF"
        }
        if lower.hasSuffix("-bit") {
            return "\(variant.bits)"
        }
        return variant.shortTitle
    }

    private var interactionEnabled: Bool {
        !model.isBusy && !model.isGenerating
    }

    private var canStartDownload: Bool {
        !model.isBusy
    }

    private var downloadingVariant: ModelVariant? {
        family.variants.first { variant in
            if case .downloading = library.status(for: variant) {
                return true
            }
            return false
        }
    }

    // MARK: - Actions

    private func canSelect(_ variant: ModelVariant) -> Bool {
        library.isDownloaded(variant)
            && variant.id != model.variant.id
            && !model.isGenerating
            && !model.isBusy
    }

    private func select(_ variant: ModelVariant) {
        guard canSelect(variant) else { return }
        Task {
            await model.activateVariant(variant)
        }
    }

    private func delete(_ variant: ModelVariant) {
        pendingDeletion = nil
        Task {
            await model.removeVariant(variant, library: library)
        }
    }

    private func deleteMessage(for variant: ModelVariant) -> String {
        if variant.id == model.variant.id,
            let fallback = ChatModel.fallbackVariant(
                after: variant, downloaded: library.downloadedVariants)
        {
            return String(
                localized:
                    "\(variant.title) · \(variant.approximateSize). Чат переключится на \(fallback.title), диалог сохранится. Файлы будут удалены из кэша — модель можно скачать снова."
            )
        }
        if variant.id == model.variant.id, model.isReady {
            return String(
                localized:
                    "\(variant.title) · \(variant.approximateSize). Модель будет выгружена из памяти, диалог сохранится. Файлы будут удалены из кэша — модель можно скачать снова."
            )
        }
        return String(
            localized:
                "\(variant.title) · \(variant.approximateSize). Файлы будут удалены из кэша — модель можно скачать снова."
        )
    }
}

#if DEBUG
    #Preview("Модель") {
        NavigationStack {
            ModelFamilyDetailView(
                family: ModelCatalog.families[0],
                model: .preview(),
                library: .preview(
                    downloaded: Set(ModelCatalog.families[0].variants.prefix(2).map(\.id))
                )
            )
        }
    }
#endif
