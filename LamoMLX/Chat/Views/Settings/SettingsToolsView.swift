import SwiftUI

/// Network tools, automatic link reading and the optional search backend.
/// Explanations live behind the question-mark buttons, so the screen is a
/// short list of decisions instead of a wall of copy.
@MainActor
struct SettingsToolsView: View {
    let model: ChatModel
    @State private var searxngDraft: String
    @State private var saveTask: Task<Void, Never>?

    init(model: ChatModel) {
        self.model = model
        _searxngDraft = State(initialValue: model.searchConfiguration.searXNGBaseURL)
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Сеть")) {
            VStack(spacing: 10) {
                hero
                toolsCard
                searchCard
            }
        }
        .onChange(of: searxngDraft) { _, value in
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                persistDraft(value)
            }
        }
        .onDisappear {
            saveTask?.cancel()
            saveTask = nil
            persistDraft(searxngDraft)
        }
    }

    private func persistDraft(_ value: String) {
        var configuration = model.searchConfiguration
        configuration.searXNGBaseURL = value
        model.updateSearchConfiguration(configuration)
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            icon: "network",
            title: String(localized: "Сетевые инструменты"),
            summary: String(
                localized: "Поиск, чтение ссылок и погода. Без этого приложение работает полностью офлайн."
            ),
            status: SettingsHeroStatus(
                label: model.networkToolsEnabled
                    ? String(localized: "Включены")
                    : String(localized: "Выключены"),
                tint: model.networkToolsEnabled
                    ? LAMColor.textPrimary : LAMColor.textTertiary,
                isActive: model.networkToolsEnabled
            )
        ) {
            LAMTag(text: model.searchConfiguration.statusTitle)
                .fixedSize()
            if model.networkToolsEnabled, model.autoReadLinksEnabled {
                LAMTag(text: String(localized: "ссылки"))
                    .fixedSize()
            }
        }
    }

    // MARK: - Tools

    private var toolsCard: some View {
        SettingsCard(
            title: String(localized: "Инструменты"),
            icon: "switch.2",
            spacing: 10,
            verticalPadding: 12
        ) {
            SettingsToggleRow(
                title: String(localized: "Разрешить сетевые инструменты"),
                isOn: toolsBinding,
                help: SettingsHelp(
                    title: String(localized: "Сетевые инструменты"),
                    text: String(
                        localized: "Поиск, чтение ссылок и погода. Без этого приложение работает полностью офлайн."
                    )
                )
            )

            LAMDivider()

            SettingsToggleRow(
                title: String(localized: "Автоматически читать ссылки"),
                isOn: autoReadBinding,
                help: SettingsHelp(
                    title: String(localized: "Автоматическое чтение ссылок"),
                    text: String(
                        localized: "Первая ссылка из сообщения открывается до ответа. Если выключено, модель может открыть её сама."
                    )
                ),
                isEnabled: model.networkToolsEnabled
            )
        }
    }

    private var searchCard: some View {
        SettingsCard(
            title: String(localized: "Поиск"),
            icon: "magnifyingglass",
            spacing: 10,
            verticalPadding: 12
        ) {
            HStack(spacing: 6) {
                Text(String(localized: "Сервис"))
                    .font(LAMFont.body(14))
                    .foregroundStyle(LAMColor.textPrimary)

                SettingsInfoButton(
                    help: SettingsHelp(
                        title: model.searchConfiguration.provider.title,
                        text: model.searchConfiguration.provider.note
                    ),
                    side: 16
                )

                Spacer(minLength: 8)

                Picker(String(localized: "Сервис"), selection: providerBinding) {
                    ForEach(SearchConfiguration.Provider.available, id: \.self) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                // A menu picker wraps its label to fit; "Duck-DuckGo" split
                // over two lines reads as a typo.
                .fixedSize()
            }
            .opacity(model.networkToolsEnabled ? 1 : 0.45)
            .disabled(!model.networkToolsEnabled)

            if model.searchConfiguration.provider == .searXNG {
                LAMDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(LAMColor.textTertiary)

                        TextField(
                            "https://searx.example.org",
                            text: $searxngDraft
                        )
                        .textFieldStyle(.plain)
                        .font(LAMFont.body(13))
                        .autocorrectionDisabled()
                        #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                        #endif

                        SettingsInfoButton(
                            help: SettingsHelp(
                                title: String(localized: "Адрес инстанса"),
                                text: String(
                                    localized: "Публичный HTTPS-инстанс с включённым JSON API. Локальные адреса блокируются защитой сети."
                                )
                            ),
                            side: 16
                        )
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .lamPanel(cornerRadius: 10)

                    if let searxngValidation {
                        Label(searxngValidation, systemImage: "exclamationmark")
                            .font(LAMFont.mono(9.5))
                            .foregroundStyle(LAMColor.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(model.networkToolsEnabled ? 1 : 0.45)
                .disabled(!model.networkToolsEnabled)
            }

            LAMDivider()

            SettingsToggleRow(
                title: String(localized: "Строгая фильтрация выдачи"),
                isOn: safeSearchBinding,
                help: SettingsHelp(
                    title: String(localized: "Строгая фильтрация выдачи"),
                    text: String(localized: "Скрывает взрослые результаты в выдаче поисковика.")
                ),
                isEnabled: model.networkToolsEnabled
            )

            privacyNote
        }
    }

    private var privacyNote: some View {
        LAMBannerShell {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "lock")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.top, 2)

                Text(
                    String(localized: "Поисковые запросы и адреса открытых страниц уходят выбранному сервису. ")
                        + String(localized: "Модель, история и изображения остаются на устройстве.")
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var toolsBinding: Binding<Bool> {
        Binding(
            get: { model.networkToolsEnabled },
            set: { model.setNetworkToolsEnabled($0) }
        )
    }

    private var autoReadBinding: Binding<Bool> {
        Binding(
            get: { model.autoReadLinksEnabled },
            set: { model.setAutoReadLinksEnabled($0) }
        )
    }

    private var safeSearchBinding: Binding<Bool> {
        Binding(
            get: { model.searchConfiguration.safeSearch },
            set: { value in
                var configuration = model.searchConfiguration
                configuration.safeSearch = value
                model.updateSearchConfiguration(configuration)
            }
        )
    }

    private var providerBinding: Binding<SearchConfiguration.Provider> {
        Binding(
            get: { model.searchConfiguration.provider },
            set: { provider in
                var configuration = model.searchConfiguration
                configuration.provider = provider
                model.updateSearchConfiguration(configuration)
            }
        )
    }

    private var searxngValidation: String? {
        let trimmed = searxngDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Без адреса сервера модель не сможет искать в интернете.") }
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https" else {
            return String(localized: "Нужен адрес вида https://…")
        }
        guard NetworkSafety.isAllowed(url) else {
            return String(localized: "Адрес отклонён: локальные и служебные хосты запрещены.")
        }
        return nil
    }
}

#if DEBUG
    #Preview("Сеть") {
        NavigationStack {
            SettingsToolsView(model: .preview())
        }
    }
#endif
