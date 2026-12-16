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
                            badge: generationBadge
                        ) {
                            SettingsGenerationView(
                                draft: $draft,
                                variant: model.variant
                            )
                        }
                    }

                    section(title: String(localized: "Данные и сеть")) {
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

                    footer
                }
            }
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

    /// Recommended values are the quiet default and need no pill; a badge
    /// appears only when something was changed, so it actually signals.
    private var generationBadge: SettingsMenuBadge? {
        guard GenerationDraft.isCustomized(draft, for: model.variant) else { return nil }
        return SettingsMenuBadge(text: String(localized: "Изменены"), isActive: true)
    }

    private var generationSubtitle: String {
        let temperature = LAMFormat.decimal(Double(draft.temperature))
        let topP = LAMFormat.decimal(Double(draft.topP))
        return "T \(temperature) · top-p \(topP) · \(draft.contextTokens / 1024)K"
    }

    private var toolsSubtitle: String {
        guard model.networkToolsEnabled else { return String(localized: "Работа офлайн") }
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

#if DEBUG
    #Preview("Настройки") {
        SettingsView(
            model: .preview(),
            library: .preview(
                downloaded: Set(ModelCatalog.families.prefix(3).flatMap { $0.variants.prefix(2) }.map(\.id))
            )
        )
    }
#endif
