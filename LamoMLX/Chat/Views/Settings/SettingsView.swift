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

    @Environment(\.dismiss) private var dismiss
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
            ScrollView {
                VStack(spacing: 12) {
                    modelHero
                    actionsCard
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.screenBackground.ignoresSafeArea())
            .navigationTitle(String(localized: "Настройки"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .navigationChromeBackground()
            #endif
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
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Готово")) {
                    dismiss()
                }
                .font(.system(.footnote, weight: .medium))
                .tint(LAMColor.textPrimary)
            }
        }
        .onDisappear {
            model.flushSettingsSave()
            model.applySettingsIfNeeded()
        }
        #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(LAMColor.background)
        #endif
    }

    // MARK: - Current model

    private var modelHero: some View {
        NavigationLink {
            SettingsModelsView(model: model, library: library)
        } label: {
            SettingsModelHero(model: model, library: library)
        }
        .buttonStyle(.plain)
        .accessibilityHint(String(localized: "Открыть библиотеку моделей"))
    }

    // MARK: - Actions

    /// One card instead of four labelled sections: rows are cheap to scan and
    /// each subtitle already carries the live state.
    private var actionsCard: some View {
        CardSurface {
            VStack(spacing: 0) {
                NavigationLink {
                    SettingsSystemPromptView(draft: $draft)
                } label: {
                    SettingsMenuRow(
                        icon: "text.bubble",
                        title: String(localized: "Системный промпт"),
                        subtitle: promptSubtitle
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                NavigationLink {
                    SettingsGenerationView(
                        draft: $draft,
                        weightsBytes: model.variant.weightsBytes
                    )
                } label: {
                    SettingsMenuRow(
                        icon: "slider.horizontal.3",
                        title: String(localized: "Параметры генерации"),
                        subtitle: generationSubtitle
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                NavigationLink {
                    SettingsMemoryView(model: model)
                } label: {
                    SettingsMenuRow(
                        icon: "brain",
                        title: String(localized: "Память"),
                        subtitle: memorySubtitle
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                NavigationLink {
                    SettingsToolsView(model: model)
                } label: {
                    SettingsMenuRow(
                        icon: "network",
                        title: String(localized: "Инструменты"),
                        subtitle: toolsSubtitle
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                NavigationLink {
                    BenchmarkView(model: model, library: library)
                } label: {
                    SettingsMenuRow(
                        icon: "chart.bar.xaxis",
                        title: String(localized: "Бенчмарк"),
                        subtitle: String(localized: "Скорость, память и качество")
                    )
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy || model.isGenerating)
            }
        }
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
        let temperature = Double(draft.temperature).formatted(
            .number.precision(.fractionLength(1)))
        let topP = Double(draft.topP).formatted(
            .number.precision(.fractionLength(1)))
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
