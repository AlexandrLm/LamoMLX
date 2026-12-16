import SwiftUI

/// Settings index: the current model in a compact hero, then one list of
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
                VStack(spacing: 12) {
                    modelHero

                    VStack(alignment: .leading, spacing: 8) {
                        CardSectionHeader(title: String(localized: "Разделы"))
                            .padding(.horizontal, 4)

                        actionsCard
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
        .buttonStyle(LAMPressableStyle(scale: 0.992, pressedOpacity: 0.96))
        .accessibilityHint(String(localized: "Открыть библиотеку моделей"))
    }

    // MARK: - Actions

    /// One card instead of four labelled sections: rows are cheap to scan and
    /// each subtitle already carries the live state.
    private var actionsCard: some View {
        CardSurface {
            VStack(spacing: 0) {
                menuLink(
                    icon: "text.bubble",
                    title: String(localized: "Системный промпт"),
                    subtitle: promptSubtitle
                ) {
                    SettingsSystemPromptView(draft: $draft)
                }

                rowDivider

                menuLink(
                    icon: "slider.horizontal.3",
                    title: String(localized: "Параметры генерации"),
                    subtitle: generationSubtitle
                ) {
                    SettingsGenerationView(
                        draft: $draft,
                        weightsBytes: model.variant.weightsBytes
                    )
                }

                rowDivider

                menuLink(
                    icon: "brain",
                    title: String(localized: "Память"),
                    subtitle: memorySubtitle
                ) {
                    SettingsMemoryView(model: model)
                }

                rowDivider

                menuLink(
                    icon: "network",
                    title: String(localized: "Инструменты"),
                    subtitle: toolsSubtitle
                ) {
                    SettingsToolsView(model: model)
                }

                rowDivider

                menuLink(
                    icon: "chart.bar.xaxis",
                    title: String(localized: "Бенчмарк"),
                    subtitle: String(localized: "Скорость, память и качество")
                ) {
                    BenchmarkView(model: model, library: library)
                }
                .disabled(model.isBusy || model.isGenerating)
            }
        }
    }

    private func menuLink<Destination: View>(
        icon: String,
        title: String,
        subtitle: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            SettingsMenuRow(icon: icon, title: title, subtitle: subtitle)
        }
        .buttonStyle(
            LAMPressableStyle(highlight: LAMColor.surfaceMuted.opacity(0.7))
        )
    }

    private var rowDivider: some View {
        LAMDivider()
            .padding(.leading, 58)
    }

    private var memorySubtitle: String {
        let memory = model.memory
        guard memory.isAvailable else { return String(localized: "Недоступна") }
        return String(
            localized:
                "Фактов: \(memory.stats.active) · фрагментов: \(memory.stats.chunks)"
        )
    }

    private var promptSubtitle: String {
        let count = draft.systemPrompt.count
        return count == 0 ? String(localized: "Отключён") : String(localized: "\(count) символов")
    }

    private var generationSubtitle: String {
        let temperature = LAMFormat.decimal(Double(draft.temperature))
        let topP = LAMFormat.decimal(Double(draft.topP))
        return "T \(temperature) · top-p \(topP) · \(draft.contextTokens / 1024)K"
    }

    private var toolsSubtitle: String {
        guard model.networkToolsEnabled else { return String(localized: "Выключены") }
        let search = model.searchConfiguration.provider.title
        return model.autoReadLinksEnabled ? String(localized: "\(search) · ссылки") : search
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
        .padding(.top, 2)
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
