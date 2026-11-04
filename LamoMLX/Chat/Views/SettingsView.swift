import SwiftUI

/// Settings index: a short menu of categories, each opening its own focused
/// screen. Stacking every control on one page made the sheet hard to scan.
struct SettingsView: View {
    let model: ChatModel
    let library: ModelLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var draft: GenerationSettings

    init(model: ChatModel, library: ModelLibrary) {
        self.model = model
        self.library = library
        _draft = State(initialValue: model.settings)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    currentModelCard
                    modelMenu
                    generationMenu
                    toolsMenu
                    checkingMenu
                    footnote
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.screenBackground.ignoresSafeArea())
            .navigationTitle("Настройки")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(LAMColor.background, for: .navigationBar)
            #endif
                .task {
                    library.refresh()
                }
                .onChange(of: draft) { _, newSettings in
                    model.updateSettings(newSettings)
                }
                .onChange(of: model.phase) { _, phase in
                    if phase == .ready {
                        library.refresh()
                    }
                }
                .alert("Не получилось", isPresented: errorBinding) {
                    Button("OK", role: .cancel) {
                        library.clearError()
                    }
                } message: {
                    Text(library.errorMessage ?? "Неизвестная ошибка.")
                }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") {
                    dismiss()
                }
                .font(LAMFont.label(13))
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

    private var currentModelCard: some View {
        CardSurface {
            HStack(spacing: 12) {
                LAMIconTile(
                    systemName: model.variant.supportsImages ? "photo" : "cpu",
                    side: 42
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Текущая модель")
                        .font(LAMFont.micro(9))
                        .tracking(1.1)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)

                    Text(model.variant.title)
                        .font(LAMFont.label(15))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text("\(model.variant.approximateSize) · \(model.variant.note)")
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                LAMStatusCaption(text: statusText, isActive: model.isReady)
            }
            .padding(16)
        }
    }

    private var statusText: String {
        switch model.phase {
        case .idle:
            "ожидание"
        case .downloading(let progress):
            progress > 0 ? "скачивание \(Int(progress * 100))%" : "скачивание"
        case .loading:
            "загрузка"
        case .failed:
            "ошибка"
        case .ready:
            model.isGenerating ? "отвечает" : "готова"
        }
    }

    // MARK: - Menu

    private var modelMenu: some View {
        menuSection(title: "Модель") {
            NavigationLink {
                SettingsModelsView(model: model, library: library)
            } label: {
                SettingsMenuRow(
                    icon: "cpu",
                    title: "Модели",
                    subtitle:
                        "\(downloadedCount) из \(ModelCatalog.variants.count) скачано"
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var generationMenu: some View {
        menuSection(title: "Генерация") {
            NavigationLink {
                SettingsSystemPromptView(draft: $draft)
            } label: {
                SettingsMenuRow(
                    icon: "text.bubble",
                    title: "Системный промт",
                    subtitle: promptSubtitle
                )
            }
            .buttonStyle(.plain)

            LAMDivider()
                .padding(.leading, 60)

            NavigationLink {
                SettingsGenerationView(
                    draft: $draft,
                    weightsBytes: model.variant.weightsBytes
                )
            } label: {
                SettingsMenuRow(
                    icon: "slider.horizontal.3",
                    title: "Параметры генерации",
                    subtitle: generationSubtitle
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var toolsMenu: some View {
        menuSection(title: "Сеть") {
            NavigationLink {
                SettingsToolsView(model: model)
            } label: {
                SettingsMenuRow(
                    icon: "network",
                    title: "Инструменты",
                    subtitle: toolsSubtitle
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var checkingMenu: some View {
        menuSection(title: "Проверка") {
            NavigationLink {
                BenchmarkView(model: model, library: library)
            } label: {
                SettingsMenuRow(
                    icon: "chart.bar.xaxis",
                    title: "Бенчмарк",
                    subtitle: "Скорость, память и качество"
                )
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy || model.isGenerating)
        }
    }

    private func menuSection<Rows: View>(
        title: String,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionLabel(title: title)
                .padding(.horizontal, 4)

            CardSurface {
                VStack(spacing: 0) {
                    rows()
                }
            }
        }
    }

    private var downloadedCount: Int {
        ModelCatalog.variants.count { library.isDownloaded($0) }
    }

    private var promptSubtitle: String {
        let count = draft.systemPrompt.count
        return count == 0 ? "Отключён" : "\(count.formatted()) символов"
    }

    private var generationSubtitle: String {
        let temperature = Double(draft.temperature).formatted(
            .number.precision(.fractionLength(1)))
        let topP = Double(draft.topP).formatted(
            .number.precision(.fractionLength(1)))
        return "T \(temperature) · top-p \(topP) · \(draft.contextTokens / 1024)K"
    }

    private var toolsSubtitle: String {
        guard model.networkToolsEnabled else { return "Выключены" }
        let search = model.searchConfiguration.provider.title
        return model.autoReadLinksEnabled ? "\(search) · ссылки" : search
    }

    // MARK: - Footer

    private var footnote: some View {
        Text("Изменения сохраняются автоматически и применяются к следующему ответу.")
            .font(LAMFont.mono(9.5))
            .foregroundStyle(LAMColor.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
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
