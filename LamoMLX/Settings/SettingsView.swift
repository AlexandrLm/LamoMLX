import SwiftUI

/// Settings index: the current model on a dot field, the two modes people
/// flip most as one-tap tiles, then groups of rows that show their live values. Every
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
    @State private var voice: VoicePreferences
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
        _voice = State(initialValue: VoiceSettingsStore.load())
    }

    var body: some View {
        NavigationStack {
            SettingsScreen(title: String(localized: "Настройки")) {
                VStack(spacing: 0) {
                    modelHero
                        // The dot field runs edge to edge; the content inside
                        // still lines up with the rows below.
                        .padding(.horizontal, -LAMSpace.screen)
                        .padding(.top, -16)

                    modes

                    SettingsSectionLabel(title: String(localized: "Ответы"))
                    SettingsGroup { answerRows }

                    SettingsSectionLabel(title: String(localized: "Данные и сеть"))
                    SettingsGroup { dataRows }

                    footer
                        .padding(.top, LAMSpace.section)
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
        .buttonStyle(.lamCard)
        .accessibilityHint(String(localized: "Открыть библиотеку моделей"))
    }

    // MARK: - Quick modes

    /// Reasoning and network access are the switches people flip most, so
    /// they sit on the index as tiles instead of one level down.
    private var modes: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: LAMSpace.cards))
            : AnyLayout(HStackLayout(spacing: LAMSpace.cards))

        return layout {
            if model.variant.supportsReasoning {
                Toggle(String(localized: "Рассуждения"), isOn: $draft.thinkingEnabled)
                    .toggleStyle(
                        SettingsModeToggleStyle(
                            icon: "brain",
                            caption: draft.thinkingEnabled
                                ? String(localized: "Думает")
                                : String(localized: "Сразу")
                        )
                    )
            }

            Toggle(String(localized: "Сеть"), isOn: networkBinding)
                .toggleStyle(
                    SettingsModeToggleStyle(
                        icon: "globe",
                        caption: model.networkToolsEnabled
                            ? model.searchConfiguration.active.title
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

    // MARK: - Answers

    @ViewBuilder
    private var answerRows: some View {
        NavigationLink {
            SettingsSystemPromptView(draft: $draft, variant: model.variant)
        } label: {
            SettingsIndexRow(title: String(localized: "Системный промпт")) {
                Text(promptIsActive ? promptStats : String(localized: "Выкл"))
            } detail: {
                SettingsIndexCaption(text: promptPreview)
            }
        }
        .buttonStyle(.lamRow)

        NavigationLink {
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
        .buttonStyle(.lamRow)

        NavigationLink {
            SettingsVoiceView(preferences: $voice, library: library)
        } label: {
            SettingsIndexRow(title: String(localized: "Голос")) {
                SettingsIndexCaption(text: voiceSubtitle)
            }
        }
        .buttonStyle(.lamRow)
    }

    // MARK: - Data and network

    @ViewBuilder
    private var dataRows: some View {
        NavigationLink {
            SettingsStorageView(model: model, library: library)
        } label: {
            SettingsIndexRow(title: String(localized: "Хранилище")) {
                Text(storageTotals)
            } detail: {
                storageDetail
            }
        }
        .buttonStyle(.lamRow)

        NavigationLink {
            SettingsNotebooksView(notebooks: notebooks)
        } label: {
            SettingsIndexRow(title: String(localized: "Блокноты")) {
                SettingsIndexCaption(text: notebooksSubtitle)
            }
        }
        .buttonStyle(.lamRow)

        NavigationLink {
            SettingsToolsView(model: model)
        } label: {
            SettingsIndexRow(title: String(localized: "Сеть")) {
                SettingsIndexCaption(text: toolsSubtitle)
            }
        }
        .buttonStyle(.lamRow)

        NavigationLink {
            SettingsAboutView()
        } label: {
            SettingsIndexRow(title: String(localized: "О приложении")) {
                SettingsIndexCaption(text: SettingsAboutView.version)
            }
        }
        .buttonStyle(.lamRow)
    }

    @ViewBuilder
    private var storageDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                        text: String(localized: "Свободно \(ByteSizeFormatter.file(free))")
                    )
                }

                Spacer(minLength: 8)

                if let downloads = downloadCount {
                    SettingsSignalLabel(text: String(localized: "Загрузка · \(downloads)"))
                }
            }
        }
    }

    // MARK: - Values

    private var promptIsActive: Bool {
        draft.effectiveSystemPrompt != nil
    }

    private var promptStats: String {
        let count = draft.systemPrompt.count
        let tokens = PromptComposition.estimatedTokens(draft.systemPrompt)
        return String(localized: "\(count) симв. · ≈ \(LAMFormat.decimal(tokens)) ток.")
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
        let isSystem = model.variant.isSystem
        let context = SettingsValueLine.Item(key: "", value: contextLabel)
        // Untouched sampling of the system model is not a set of numbers: the
        // system chooses it.
        if isSystem, draft.matchesSampling(.systemChoice) { return [context] }
        var items: [SettingsValueLine.Item] = [
            .init(key: "T", value: LAMFormat.decimal(Double(draft.temperature))),
            .init(key: "p", value: LAMFormat.decimal(Double(draft.topP))),
        ]
        if !isSystem { items.append(.init(key: "k", value: "\(draft.topK)")) }
        return items + [context]
    }

    private var contextLabel: String {
        let tokens = draft.contextTokens
        return tokens >= 1_048_576 ? "1M" : "\(tokens / 1024)K"
    }

    private var storageTotals: String {
        let used = library.totalDiskBytes
        let usedText = used > 0 ? ByteSizeFormatter.file(used) : String(localized: "пусто")
        guard let free = library.availableDiskBytes else { return usedText }
        return "\(usedText) / \(ByteSizeFormatter.file(used + free))"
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
        let search = model.searchConfiguration.active.title
        return model.autoReadLinksEnabled ? String(localized: "\(search) · ссылки") : search
    }

    private var voiceSubtitle: String {
        let language = VoiceSettingsStore.selectionTitle(for: voice.language?.code)
        return "\(language) · \(voice.persona.title)"
    }

    // MARK: - Footer

    /// The dot-matrix signature assembles itself each time the sheet opens:
    /// the one moment of motion on an otherwise still screen.
    private var footer: some View {
        VStack(spacing: 0) {
            LAMWordmark(dotSize: 3, spacing: 2.6, animates: true)

            SettingsFootnote(
                text: String(
                    localized:
                        "Изменения сохраняются автоматически и применяются к следующему ответу."
                ))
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
