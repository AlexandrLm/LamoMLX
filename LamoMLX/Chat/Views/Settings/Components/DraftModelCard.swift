import SwiftUI

/// Optional accelerator of a model family, right under the choice of
/// precision and built from the same parts: one recommended drafter with one
/// button. The other builds stay folded until someone looks for them.
struct DraftModelCard: View {
    let family: ModelFamily
    let model: ChatModel
    let library: ModelLibrary

    @State private var chosenID: String?
    @State private var showsBuilds: Bool
    @State private var confirmsDeletion = false

    init(
        family: ModelFamily, model: ChatModel, library: ModelLibrary, showsBuilds: Bool = false
    ) {
        self.family = family
        self.model = model
        self.library = library
        _showsBuilds = State(initialValue: showsBuilds)
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 12) {
                header

                Text(
                    String(
                        localized:
                            "Маленькая модель-помощник предлагает продолжение, а \(family.title) проверяет его за один проход. Ответы того же качества, но пишутся быстрее."
                    )
                )
                .font(.system(.footnote))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                if showsBuilds { builds }

                buildLine
                if options.count == 1 { summaryLine }
                actionRow

                if let warning { warningLine(warning) }
            }
            .padding(14)
        }
        .animation(.easeOut(duration: 0.18), value: showsBuilds)
        .animation(.easeOut(duration: 0.18), value: library.status(for: draft))
        .animation(.easeOut(duration: 0.18), value: enabled)
        .confirmationDialog(
            String(localized: "Удалить \(draft.title)?"),
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить"), role: .destructive) {
                model.removeDraft(draft, library: library)
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(DraftModelCard.deletionMessage)
        }
    }

    static var deletionMessage: String {
        String(
            localized:
                "Ответы станут писаться с обычной скоростью. Ускоритель можно скачать снова.")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled != nil ? LAMColor.accent : LAMColor.textTertiary)
                .accessibilityHidden(true)

            Text(String(localized: "Ускорение"))
                .font(.system(.headline, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)

            SettingsInfoButton(
                help: SettingsHelp(
                    title: String(localized: "Ускорение"),
                    text: String(
                        localized:
                            "Сильнее всего помогает там, где текст предсказуем: в расчётах, рассуждениях и коде. В свободном тексте прирост меньше. Ускоритель занимает место на диске и память, пока модель загружена. В блокнотах и звонках он не используется."
                    )
                ),
                side: 15
            )

            Spacer(minLength: 6)

            if enabled != nil || anyDownloaded {
                Toggle(String(localized: "Ускорение"), isOn: enabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(LAMColor.accent)
                    .controlSize(.small)
                    .disabled(!interactionEnabled)
            }
        }
        .frame(minHeight: 24)
    }

    // MARK: - Builds

    private var builds: some View {
        VStack(alignment: .leading, spacing: 8) {
            segments(architectures.map { ($0.title, $0 == draft.architecture) }) { index in
                choose(architectures[index], bits: draft.bits)
            }

            if bitOptions.count > 1 {
                segments(bitOptions.map { ("\($0)-bit", $0 == draft.bits) }) { index in
                    choose(draft.architecture, bits: bitOptions[index])
                }
            }

            summaryLine
        }
        .transition(.opacity)
    }

    private var summaryLine: some View {
        Text(draft.architecture.summary)
            .font(LAMFont.mono(9.5))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func segments(
        _ items: [(title: String, isSelected: Bool)], select: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                Button {
                    select(index)
                } label: {
                    Text(item.title)
                        .font(
                            .system(
                                .caption, design: .monospaced,
                                weight: item.isSelected ? .bold : .medium)
                        )
                        .foregroundStyle(
                            item.isSelected ? LAMColor.onSignal : LAMColor.textSecondary
                        )
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            item.isSelected ? LAMColor.signal : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
    }

    /// The build the button below acts on, and the way to the other ones.
    private var buildLine: some View {
        HStack(spacing: 6) {
            Text(draft.title)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)

            if draft.isRecommended {
                LAMBadge(
                    text: String(localized: "Рекомендуем"),
                    tint: LAMColor.accent,
                    fill: .tinted(LAMColor.accent),
                    borderTint: .clear,
                    size: .compact,
                    tracking: 0.3
                )
            }

            Spacer(minLength: 6)

            if options.count > 1 { buildsButton }
        }
    }

    private var buildsButton: some View {
        Button {
            showsBuilds.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(
                    showsBuilds
                        ? String(localized: "Свернуть") : String(localized: "Варианты")
                )
                .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(showsBuilds ? 180 : 0))
            }
            .font(.system(.caption, weight: .medium))
            .foregroundStyle(LAMColor.textSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Action

    @ViewBuilder
    private var actionRow: some View {
        HStack(spacing: 8) {
            switch library.status(for: draft) {
            case .downloading(let progress):
                capsule {
                    LAMActivityDots(dotCount: 4, diameter: 3.5, spacing: 3, active: true)
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.system(.caption, design: .monospaced, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .monospacedDigit()
                    LAMProgressBar(
                        value: progress, label: String(localized: "Скачивается \(draft.title)"))
                }
                cancelButton
            case .queued:
                capsule {
                    LAMActivityDots(dotCount: 4, diameter: 3.2, spacing: 2.5, active: true)
                    Text(String(localized: "В очереди"))
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textSecondary)
                }
                cancelButton
            case .downloaded:
                if enabled == draft {
                    capsule(isActive: warning == nil) {
                        LAMSignalDot(
                            color: warning == nil ? LAMColor.accent : LAMColor.warning,
                            diameter: 6, pulses: isRunning)
                        Text(
                            warning == nil
                                ? String(localized: "Включён") : String(localized: "Не запущен")
                        )
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textPrimary)
                    }
                } else {
                    Button {
                        model.selectDraft(draft, familyID: family.id)
                    } label: {
                        Text(String(localized: "Использовать")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LAMPrimaryButtonStyle())
                    .disabled(!interactionEnabled)
                }
                deleteButton
            case .partial, .notDownloaded:
                Button {
                    library.download(draft)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down").font(.system(size: 11, weight: .bold))
                        Text(downloadTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LAMPrimaryButtonStyle())
                if library.hasCachedData(draft) { deleteButton }
            }
        }
    }

    private var downloadTitle: String {
        let size = ByteSizeFormatter.label(draft.weightsBytes)
        return library.hasCachedData(draft)
            ? String(localized: "Докачать \(size)") : String(localized: "Скачать · \(size)")
    }

    private func capsule<Content: View>(
        isActive: Bool = false, @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 8, content: content)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                isActive ? LAMColor.wash(LAMColor.accent, 0.14) : LAMColor.surfaceMuted,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isActive ? LAMColor.accent.opacity(0.35) : LAMColor.border, lineWidth: 0.75))
    }

    private var cancelButton: some View {
        circleButton("xmark", label: String(localized: "Отменить загрузку")) {
            library.cancel(.draft(draft))
        }
    }

    @ViewBuilder
    private var deleteButton: some View {
        if interactionEnabled {
            circleButton("trash", label: String(localized: "Удалить \(draft.title)")) {
                confirmsDeletion = true
            }
        }
    }

    private func circleButton(
        _ systemName: String, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 36, height: 36)
                .background(LAMColor.surfaceMuted, in: Circle())
                .overlay(Circle().strokeBorder(LAMColor.border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func warningLine(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.system(.caption2))
            .foregroundStyle(LAMColor.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - State

    /// Builds that can be downloaded, and older ones still on device.
    private var options: [DraftModel] {
        DraftModel.compatible(withFamily: family.id).filter {
            $0.isOffered || library.isDownloaded($0)
        }
    }

    private var architectures: [DraftModel.Architecture] {
        DraftModel.Architecture.allCases.filter { architecture in
            options.contains { $0.architecture == architecture }
        }
    }

    private var bitOptions: [Int] {
        options.filter { $0.architecture == draft.architecture }.map(\.bits)
    }

    /// The build shown: the one picked here, the one in use, one that is
    /// already on device, or the recommendation.
    private var draft: DraftModel {
        options.first { $0.id == chosenID } ?? options.first { $0 == enabled }
            ?? options.first { library.isDownloaded($0) }
            ?? options.first { $0.isRecommended } ?? options[0]
    }

    private var enabled: DraftModel? { model.selectedDraft(familyID: family.id) }

    private var anyDownloaded: Bool { options.contains { library.isDownloaded($0) } }

    private var isRunning: Bool { model.isReady && model.draftState == .active(draft.id) }

    private var interactionEnabled: Bool { !model.isBusy && !model.isGenerating }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { enabled != nil },
            set: { isOn in
                let next =
                    library.isDownloaded(draft)
                    ? draft : options.first { library.isDownloaded($0) }
                model.selectDraft(isOn ? next : nil, familyID: family.id)
            })
    }

    /// Why answers are written without the drafter although it is on.
    private var warning: String? {
        guard model.isReady, model.variant.familyID == family.id, enabled == draft,
            library.isDownloaded(draft), case .unavailable(let reason) = model.draftState
        else { return nil }
        return reason
    }

    private func choose(_ architecture: DraftModel.Architecture, bits: Int) {
        let builds = options.filter { $0.architecture == architecture }
        chosenID = (builds.first { $0.bits == bits } ?? builds.first)?.id
    }
}

#if DEBUG
    #Preview("Ускорение") {
        let family = ModelCatalog.families.first { $0.id == ModelFamily.textID }!
        return ScrollView {
            VStack(spacing: 14) {
                DraftModelCard(family: family, model: .preview(), library: .preview(downloaded: []))
                DraftModelCard(
                    family: family, model: .preview(),
                    library: .preview(downloaded: [DraftModel.all[1].id]), showsBuilds: true)
            }
            .padding(16)
        }
        .background(Color.screenBackground)
    }
#endif
