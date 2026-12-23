import SwiftUI

/// Settings index: the current model on a dot field, the two modes people
/// flip most as one-tap tiles, then rows that show their live values. Every
/// control lives one level deep, so this page answers "what is the state right
/// now" without opening anything.
struct SettingsView: View {
    let model: ChatModel
    let library: ModelLibrary
    let notebooks: NotebookController
    /// The chat picker found no installed checkpoint and asked for the model
    /// library directly.
    let opensModels: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: GenerationSettings
    @State private var voiceLanguageCode: String
    @State private var showsModels = false

    init(
        model: ChatModel, library: ModelLibrary, notebooks: NotebookController,
        opensModels: Bool = false
    ) {
        self.model = model
        self.library = library
        self.notebooks = notebooks
        self.opensModels = opensModels
        _draft = State(initialValue: model.settings)
        _voiceLanguageCode = State(initialValue: VoiceSettingsStore.languageCode() ?? "")
    }

    var body: some View {
        NavigationStack {
            SettingsScreen(title: String(localized: "Настройки")) {
                VStack(spacing: 0) {
                    modelHero
                        // The dot field runs edge to edge; the content inside
                        // still lines up with the cards below.
                        .padding(.horizontal, -16)
                        .padding(.top, -16)

                    VStack(spacing: 14) {
                        modes
                        behaviorCard
                    }

                    SettingsDotLabel(title: String(localized: "Данные и сеть"))
                        .padding(.top, 30)
                        .padding(.bottom, 4)

                    dataList

                    footer
                        .padding(.top, 28)
                }
            }
            .sheetCloseToolbar()
            .task {
                if opensModels {
                    showsModels = true
                }
                library.refresh()
            }
            .navigationDestination(isPresented: $showsModels) {
                SettingsModelsView(model: model, library: library)
            }
            .onChange(of: draft) { _, newSettings in
                model.updateSettings(newSettings)
            }
            // Switching models loads that family's parameters; the draft
            // follows so the screens show what the new model will use.
            .onChange(of: model.variant.id) { _, _ in
                draft = model.settings
            }
            .onChange(of: model.phase) { _, phase in
                if phase == .ready {
                    library.refresh()
                }
            }
            .alert(String(localized: "Не получилось"), isPresented: errorBinding) {
                Button("OK", role: .cancel) {
                    library.clearError()
                }
            } message: {
                Text(library.errorMessage ?? String(localized: "Неизвестная ошибка."))
            }
        }
        .largeSheetChrome()
        .onDisappear {
            model.flushSettingsSave()
            model.applySettingsIfNeeded()
        }
    }

    // MARK: - Current model

    private var modelHero: some View {
        NavigationLink {
            SettingsModelsView(model: model, library: library)
        } label: {
            SettingsModelHero(model: model, library: library)
        }
        .buttonStyle(LAMPressableStyle(scale: 0.99, pressedOpacity: 0.8))
        .accessibilityHint(String(localized: "Открыть библиотеку моделей"))
    }

    // MARK: - Quick modes

    /// Reasoning and network access are the switches people flip most, so
    /// they sit on the index as tiles instead of one level down.
    private var modes: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))

        return layout {
            Toggle(String(localized: "Рассуждения"), isOn: $draft.thinkingEnabled)
                .toggleStyle(
                    SettingsModeToggleStyle(
                        icon: "brain",
                        caption: draft.thinkingEnabled
                            ? String(localized: "Думает")
                            : String(localized: "Сразу")
                    )
                )

            Toggle(String(localized: "Сеть"), isOn: networkBinding)
                .toggleStyle(
                    SettingsModeToggleStyle(
                        icon: "globe",
                        caption: model.networkToolsEnabled
                            ? model.searchConfiguration.provider.title
                            : String(localized: "Офлайн")
                    )
                )
        }
    }

    private var networkBinding: Binding<Bool> {
        Binding(
            get: { model.networkToolsEnabled },
            set: { model.setNetworkToolsEnabled($0) }
        )
    }

    // MARK: - Behavior

    private var behaviorCard: some View {
        CardSurface {
            VStack(spacing: 0) {
                indexLink {
                    SettingsSystemPromptView(draft: $draft, variant: model.variant)
                } label: {
                    SettingsIndexRow(title: String(localized: "Промпт")) {
                        if promptIsActive {
                            Text(promptStats)
                        } else {
                            Text(String(localized: "Выкл"))
                        }
                    } detail: {
                        SettingsIndexCaption(text: promptPreview)
                    }
                }

                rowDivider

                indexLink {
                    SettingsGenerationView(draft: $draft, variant: model.variant)
                } label: {
                    SettingsIndexRow(title: String(localized: "Генерация")) {
                        if GenerationDraft.isCustomized(draft, for: model.variant) {
                            SettingsSignalLabel(text: String(localized: "Изменены"))
                        }
                    } detail: {
                        SettingsValueLine(items: generationValues)
                    }
                }

                rowDivider

                indexLink {
                    SettingsVoiceView(languageCode: $voiceLanguageCode)
                } label: {
                    SettingsIndexRow(title: String(localized: "Голос")) {
                        SettingsIndexCaption(text: voiceSubtitle)
                    }
                }
            }
        }
    }

    // MARK: - Data and network

    /// Frameless rows: the cards above hold what shapes an answer, this list
    /// holds what the device keeps, so it reads as a quieter second tier.
    private var dataList: some View {
        VStack(spacing: 0) {
            indexLink {
                SettingsStorageView(model: model, library: library)
            } label: {
                SettingsIndexRow(title: String(localized: "Хранилище")) {
                    Text(storageTotals)
                } detail: {
                    storageDetail
                }
            }

            listDivider

            indexLink {
                SettingsNotebooksView(model: model, library: library, notebooks: notebooks)
            } label: {
                SettingsIndexRow(title: String(localized: "Блокноты")) {
                    SettingsIndexCaption(text: notebooksSubtitle)
                }
            }

            listDivider

            indexLink {
                SettingsToolsView(model: model)
            } label: {
                SettingsIndexRow(title: String(localized: "Поиск")) {
                    SettingsIndexCaption(text: toolsSubtitle)
                }
            }

            listDivider

            indexLink {
                SettingsAboutView()
            } label: {
                SettingsIndexRow(title: String(localized: "О приложении")) {
                    SettingsIndexCaption(text: SettingsAboutView.version)
                }
            }
        }
    }

    @ViewBuilder
    private var storageDetail: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let fraction = storageFraction {
                LAMDotMeter(
                    value: fraction,
                    dotDiameter: 3.4,
                    dotSpacing: 2.6,
                    label: String(localized: "Хранилище")
                )
            }

            HStack(spacing: 8) {
                if let free = library.availableDiskBytes {
                    SettingsIndexCaption(
                        text: String(localized: "Свободно \(ByteSizeFormatter.label(free))")
                    )
                }

                Spacer(minLength: 8)

                if let downloads = downloadCount {
                    SettingsSignalLabel(text: String(localized: "Загрузка · \(downloads)"))
                }
            }
        }
    }

    // MARK: - Building blocks

    private func indexLink<Destination: View, Label: View>(
        @ViewBuilder destination: () -> Destination,
        @ViewBuilder label: () -> Label
    ) -> some View {
        NavigationLink(destination: destination(), label: label)
            .buttonStyle(
                LAMPressableStyle(
                    shape: .rounded(LAMRadius.card),
                    highlight: LAMColor.surfaceMuted.opacity(0.7)
                )
            )
    }

    private var rowDivider: some View {
        LAMDivider()
            .padding(.leading, 16)
    }

    private var listDivider: some View {
        LAMDivider()
            .padding(.horizontal, 16)
    }

    // MARK: - Values

    private var promptIsActive: Bool {
        draft.effectiveSystemPrompt != nil
    }

    private var promptStats: String {
        let count = draft.systemPrompt.count
        let tokens = MetricsFormatter.estimatedTokens(text: draft.systemPrompt)
        return String(localized: "\(count) симв. · ≈ \(tokens.formatted()) ток.")
    }

    /// First line of the instruction, so the row shows what the model is told
    /// rather than only how long it is.
    private var promptPreview: String {
        guard let prompt = draft.effectiveSystemPrompt else {
            return String(localized: "Отключён")
        }
        return prompt
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? prompt
    }

    private var generationValues: [SettingsValueLine.Item] {
        [
            .init(key: "T", value: LAMFormat.decimal(Double(draft.temperature))),
            .init(key: "p", value: LAMFormat.decimal(Double(draft.topP))),
            .init(key: "k", value: "\(draft.topK)"),
            .init(key: "", value: contextLabel),
        ]
    }

    private var contextLabel: String {
        let tokens = draft.contextTokens
        return tokens >= 1_048_576 ? "1M" : "\(tokens / 1024)K"
    }

    private var storageTotals: String {
        let used = library.totalDiskBytes
        let usedText = used > 0 ? ByteSizeFormatter.label(used) : String(localized: "пусто")
        guard let free = library.availableDiskBytes else { return usedText }
        return "\(usedText) / \(ByteSizeFormatter.label(used + free))"
    }

    /// Share of the space models can use (what they hold plus what is free)
    /// that they already take. Unknown free space draws no meter at all.
    private var storageFraction: Double? {
        guard let free = library.availableDiskBytes else { return nil }
        let used = library.totalDiskBytes
        let total = used + free
        guard total > 0 else { return nil }
        // At least one lit dot once anything is stored, so a small cache does
        // not look like an empty one.
        return used > 0 ? max(Double(used) / Double(total), 0.02) : 0
    }

    private var downloadCount: Int? {
        let count = (library.activeDownload == nil ? 0 : 1) + library.queue.count
        return count > 0 ? count : nil
    }

    private var notebooksSubtitle: String {
        let companions = CompanionModel.allCases.count { library.isDownloaded($0) }
        return String(
            localized:
                "\(notebooks.notebooks.count) блокн. · доп. модели \(companions) из \(CompanionModel.allCases.count)"
        )
    }

    private var toolsSubtitle: String {
        guard model.networkToolsEnabled else { return String(localized: "Работа офлайн") }
        let search = model.searchConfiguration.provider.title
        return model.autoReadLinksEnabled ? String(localized: "\(search) · ссылки") : search
    }

    private var voiceSubtitle: String {
        let language = VoiceSettingsStore.selectionTitle(
            for: voiceLanguageCode.isEmpty ? nil : voiceLanguageCode)
        return "\(language) · Supertonic 3"
    }

    // MARK: - Footer

    /// The dot-matrix signature assembles itself each time the sheet opens:
    /// the one moment of motion on an otherwise still screen.
    private var footer: some View {
        VStack(spacing: 12) {
            LAMWordmark(dotSize: 3, spacing: 2.6, animates: true)

            Text(String(localized: "Изменения сохраняются автоматически и применяются к следующему ответу."))
                .font(LAMFont.mono(11))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity)
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    library.clearError()
                }
            }
        )
    }
}

#if DEBUG
    #Preview("Настройки") {
        let model = ChatModel.preview()
        let library = ModelLibrary.preview(
            downloaded: Set(ModelCatalog.families.prefix(3).flatMap { $0.variants.prefix(2) }.map(\.id))
        )
        SettingsView(
            model: model,
            library: library,
            notebooks: NotebookController(chat: model, library: library)
        )
    }
#endif
