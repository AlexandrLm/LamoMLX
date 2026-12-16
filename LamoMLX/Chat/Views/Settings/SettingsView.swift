import SwiftUI

/// Settings index: the current model in a compact hero, then grouped lists of
/// focused screens. Every control lives one level deep, so this page only has
/// to answer "what can I change" and "what is the state right now".
struct SettingsView: View {
    let model: ChatModel
    let library: ModelLibrary
    /// The chat picker found no installed checkpoint and asked for the model
    /// library directly.
    let opensModels: Bool

    @State private var draft: GenerationSettings
    @State private var showsModels = false

    init(model: ChatModel, library: ModelLibrary, opensModels: Bool = false) {
        self.model = model
        self.library = library
        self.opensModels = opensModels
        _draft = State(initialValue: model.settings)
    }

    var body: some View {
        NavigationStack {
            SettingsScreen(title: String(localized: "Настройки")) {
                VStack(spacing: 16) {
                    modelHero

                    section(title: String(localized: "Поведение")) {
                        menuLink(
                            icon: "text.bubble",
                            title: String(localized: "Системный промпт"),
                            subtitle: promptSubtitle,
                            badge: SettingsMenuBadge(
                                text: promptIsActive
                                    ? String(localized: "Активен")
                                    : String(localized: "Выкл"),
                                isActive: promptIsActive
                            )
                        ) {
                            SettingsSystemPromptView(draft: $draft, variant: model.variant)
                        }

                        rowDivider

                        menuLink(
                            icon: "slider.horizontal.3",
                            title: String(localized: "Параметры генерации"),
                            subtitle: generationSubtitle,
                            badge: SettingsMenuBadge(
                                text: generationBadgeTitle,
                                isActive: GenerationDraft.isCustomized(draft)
                            )
                        ) {
                            SettingsGenerationView(
                                draft: $draft,
                                weightsBytes: model.variant.weightsBytes,
                                geometry: model.variant.geometry,
                                maxContextTokens: model.variant.maxContextTokens
                            )
                        }
                    }

                    section(title: String(localized: "Данные и сеть")) {
                        menuLink(
                            icon: "brain",
                            title: String(localized: "Память"),
                            subtitle: memorySubtitle,
                            badge: SettingsMenuBadge(
                                text: model.memory.isAvailable
                                    ? String(localized: "Локально")
                                    : String(localized: "Выкл"),
                                isActive: model.memory.isAvailable
                            )
                        ) {
                            SettingsMemoryView(model: model)
                        }

                        rowDivider

                        menuLink(
                            icon: "network",
                            title: String(localized: "Инструменты"),
                            subtitle: toolsSubtitle,
                            badge: SettingsMenuBadge(
                                text: model.networkToolsEnabled
                                    ? String(localized: "Вкл")
                                    : String(localized: "Выкл"),
                                isActive: model.networkToolsEnabled
                            )
                        ) {
                            SettingsToolsView(model: model)
                        }
                    }

                    section(title: String(localized: "Диагностика")) {
                        menuLink(
                            icon: "chart.bar.xaxis",
                            title: String(localized: "Бенчмарк"),
                            subtitle: benchmarkSubtitle
                        ) {
                            BenchmarkView(model: model, library: library)
                        }
                        .disabled(isBenchmarkDisabled)
                    }

                    footer
                }
            }
            .task {
                if opensModels {
                    showsModels = true
                }
                library.refresh()
                await model.memory.refreshStats()
            }
            .navigationDestination(isPresented: $showsModels) {
                SettingsModelsView(model: model, library: library)
            }
            .onChange(of: draft) { _, newSettings in
                model.updateSettings(newSettings)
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
        .sheetCloseToolbar()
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
        .buttonStyle(
            LAMPressableStyle(
                shape: .rounded(20),
                highlight: LAMColor.surfaceMuted.opacity(0.45),
                scale: 0.992,
                pressedOpacity: 0.96
            )
        )
        .accessibilityHint(String(localized: "Открыть библиотеку моделей"))
    }

    // MARK: - Sections

    private func section<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionHeader(title: title)
                .padding(.horizontal, 4)

            CardSurface {
                VStack(spacing: 0) {
                    content()
                }
            }
        }
    }

    private func menuLink<Destination: View>(
        icon: String,
        title: String,
        subtitle: String,
        badge: SettingsMenuBadge? = nil,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            SettingsMenuRow(
                icon: icon,
                title: title,
                subtitle: subtitle,
                badge: badge
            )
        }
        .buttonStyle(
            LAMPressableStyle(highlight: LAMColor.surfaceMuted.opacity(0.7))
        )
    }

    private var rowDivider: some View {
        LAMDivider()
            .padding(.leading, 58)
    }

    private var promptIsActive: Bool {
        draft.effectiveSystemPrompt != nil
    }

    private var promptSubtitle: String {
        let count = draft.systemPrompt.count
        guard promptIsActive else { return String(localized: "Отключён") }
        let tokens = MetricsFormatter.estimatedTokens(text: draft.systemPrompt)
        return String(localized: "\(count) симв. · ≈ \(tokens.formatted()) ток.")
    }

    private var generationBadgeTitle: String {
        if let profile = GenerationCharacter.allCases.first(where: { $0.matches(draft) }) {
            return profile.title
        }
        return String(localized: "Свой")
    }

    private var generationSubtitle: String {
        let temperature = LAMFormat.decimal(Double(draft.temperature))
        let topP = LAMFormat.decimal(Double(draft.topP))
        return "T \(temperature) · top-p \(topP) · \(draft.contextTokens / 1024)K"
    }

    private var memorySubtitle: String {
        let memory = model.memory
        guard memory.isAvailable else { return String(localized: "Недоступна") }
        return String(
            localized:
                "Фактов: \(memory.stats.active) · фрагментов: \(memory.stats.chunks)"
        )
    }

    private var toolsSubtitle: String {
        guard model.networkToolsEnabled else { return String(localized: "Работа офлайн") }
        let search = model.searchConfiguration.provider.title
        return model.autoReadLinksEnabled ? String(localized: "\(search) · ссылки") : search
    }

    private var isBenchmarkDisabled: Bool {
        model.isBusy || model.isGenerating
    }

    private var benchmarkSubtitle: String {
        if isBenchmarkDisabled {
            return String(localized: "Доступно после завершения ответа")
        }
        return String(localized: "Скорость, память и качество")
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            LAMDivider()

            LAMWordmark(dotSize: 2.4, spacing: 2.2)

            Text(String(localized: "Изменения сохраняются автоматически и применяются к следующему ответу."))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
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
