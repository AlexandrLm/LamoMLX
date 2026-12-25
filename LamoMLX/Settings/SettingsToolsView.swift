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
            VStack(spacing: 0) {
                header
                SettingsGroup { toolRows }
                SettingsSectionLabel(title: String(localized: "Поиск"))
                SettingsGroup { searchRows }
                privacyNote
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

    private var header: some View {
        SettingsHeaderRow(
            title: String(localized: "Сетевые инструменты"),
            subtitle: String(
                localized: "Поиск, чтение ссылок и погода. Без этого приложение работает полностью офлайн."
            ),
            status: model.networkToolsEnabled
                ? String(localized: "Включены") : String(localized: "Выключены"),
            isActive: model.networkToolsEnabled
        )
    }

    // MARK: - Tools

    @ViewBuilder
    private var toolRows: some View {
        SettingsToggleRow(
            title: String(localized: "Разрешить сетевые инструменты"),
            isOn: toolsBinding
        )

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

    // MARK: - Search

    @ViewBuilder
    private var searchRows: some View {
        SettingsMenuRow(
            title: String(localized: "Сервис"),
            help: SettingsHelp(
                title: model.searchConfiguration.provider.title,
                text: model.searchConfiguration.provider.note
            ),
            value: model.searchConfiguration.provider.title,
            isEnabled: model.networkToolsEnabled,
            selection: providerBinding
        ) {
            ForEach(SearchConfiguration.Provider.available, id: \.self) { provider in
                Text(provider.title).tag(provider)
            }
        }

        if model.searchConfiguration.provider == .searXNG {
            serverRow
        }

        SettingsToggleRow(
            title: String(localized: "Строгая фильтрация выдачи"),
            isOn: safeSearchBinding,
            help: SettingsHelp(
                title: String(localized: "Строгая фильтрация выдачи"),
                text: String(localized: "Скрывает взрослые результаты в выдаче поисковика.")
            ),
            isEnabled: model.networkToolsEnabled
        )
    }

    private var serverRow: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRowLabel(
                    title: String(localized: "Адрес инстанса"),
                    help: SettingsHelp(
                        title: String(localized: "Адрес инстанса"),
                        text: String(
                            localized: "Публичный HTTPS-инстанс с включённым JSON API. Локальные адреса блокируются защитой сети."
                        )
                    )
                )

                TextField("https://searx.example.org", text: $searxngDraft)
                    .textFieldStyle(.plain)
                    .font(LAMFont.code)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    #endif
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .lamField()
                    .accessibilityLabel(String(localized: "Адрес инстанса"))

                if let searxngValidation {
                    LAMBanner(role: .warning, message: searxngValidation, style: .inline)
                }
            }
            .opacity(model.networkToolsEnabled ? 1 : LAMOpacity.disabled)
            .disabled(!model.networkToolsEnabled)
        }
    }

    private var privacyNote: some View {
        SettingsFootnote(
            text: String(localized: "Поисковые запросы и адреса открытых страниц уходят выбранному сервису. ")
                + String(localized: "Модель, история и изображения остаются на устройстве.")
        )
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
