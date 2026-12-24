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
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                if showsBuilds { builds }

                buildLine
                if options.count == 1 { summaryLine }
                actionRow

                if let warning {
                    LAMBanner(role: .warning, message: warning, style: .inline)
                }
            }
            .padding(16)
        }
        .lamAnimation(LAMMotion.fade, value: showsBuilds)
        .lamAnimation(LAMMotion.fade, value: library.status(for: draft))
        .lamAnimation(LAMMotion.fade, value: enabled)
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
                .font(LAMFont.icon(.regular, .semibold))
                .foregroundStyle(enabled != nil ? LAMColor.accent : LAMColor.textTertiary)
                .accessibilityHidden(true)

            Text(String(localized: "Ускорение"))
                .font(LAMFont.heading)
                .foregroundStyle(LAMColor.textPrimary)

            SettingsInfoButton(
                help: SettingsHelp(
                    title: String(localized: "Ускорение"),
                    text: String(
                        localized:
                            "Сильнее всего помогает там, где текст предсказуем: в расчётах, рассуждениях и коде. В свободном тексте прирост меньше. Ускоритель занимает место на диске и память, пока модель загружена. В блокнотах и звонках он не используется."
                    )
                )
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
            LAMSegments(
                items: architectures.map { .init(value: $0, title: $0.title) },
                selection: draft.architecture
            ) { choose($0, bits: draft.bits) }

            if bitOptions.count > 1 {
                LAMSegments(
                    items: bitOptions.map { .init(value: $0, title: "\($0)-bit") },
                    selection: draft.bits
                ) { choose(draft.architecture, bits: $0) }
            }

            summaryLine
        }
        .transition(.opacity)
    }

    private var summaryLine: some View {
        Text(draft.architecture.summary)
            .font(LAMFont.mono)
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The build the button below acts on, and the way to the other ones.
    private var buildLine: some View {
        HStack(spacing: 6) {
            Text(draft.title)
                .font(LAMFont.data)
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)

            if draft.isRecommended {
                LAMBadge.active(String(localized: "Рекомендуем"))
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
                LAMDisclosureIndicator(isExpanded: showsBuilds)
            }
            .font(LAMFont.label)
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
                LAMStateCapsule(
                    progress: progress, label: String(localized: "Скачивается \(draft.title)"))
                cancelButton
            case .queued:
                LAMStateCapsule(progress: nil, label: "")
                cancelButton
            case .downloaded:
                if enabled == draft {
                    LAMStateCapsule(isActive: warning == nil) {
                        LAMSignalDot(
                            color: warning == nil ? LAMColor.accent : LAMColor.warning,
                            diameter: 6, pulses: isRunning)
                        Text(
                            warning == nil
                                ? String(localized: "Включён") : String(localized: "Не запущен")
                        )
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
                        Image(systemName: "arrow.down").font(LAMFont.icon(.regular, .bold))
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
        let size = ByteSizeFormatter.file(draft.weightsBytes)
        return library.hasCachedData(draft)
            ? String(localized: "Докачать \(size)") : String(localized: "Скачать · \(size)")
    }

    private var cancelButton: some View {
        LAMCircleButton(systemName: "xmark", label: String(localized: "Отменить загрузку")) {
            library.cancel(.draft(draft))
        }
    }

    @ViewBuilder
    private var deleteButton: some View {
        if interactionEnabled {
            LAMCircleButton(systemName: "trash", label: String(localized: "Удалить \(draft.title)")) {
                confirmsDeletion = true
            }
        }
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
            VStack(spacing: 12) {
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
