import SwiftUI

/// Network tools, automatic link reading and the optional search backend.
/// Explanations live behind the question-mark buttons, so the screen is a
/// short list of decisions instead of a wall of copy.
@MainActor
struct SettingsToolsView: View {
    let model: ChatModel
    /// What the person types; saved after a short pause.
    @State private var draft: SearchDraft
    @State private var saveTask: Task<Void, Never>?
    @State private var check = SearchCheck.idle

    private struct SearchDraft: Equatable {
        var searXNGBaseURL: String
        var tavilyKey: String
    }

    private enum SearchCheck: Equatable {
        case idle
        case running
        case works
        case failed(String)
    }

    init(model: ChatModel) {
        self.model = model
        _draft = State(
            initialValue: SearchDraft(
                searXNGBaseURL: model.searchConfiguration.searXNGBaseURL,
                tavilyKey: model.searchConfiguration.tavilyKey))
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
        .onChange(of: draft) { _, value in
            check = .idle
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
            persistDraft(draft)
        }
    }

    private func persistDraft(_ value: SearchDraft) {
        var configuration = model.searchConfiguration
        configuration.searXNGBaseURL = value.searXNGBaseURL
        configuration.tavilyKey = value.tavilyKey
        model.updateSearchConfiguration(configuration)
    }

    private func runCheck() {
        persistDraft(draft)
        check = .running
        let checked = draft
        let configuration = model.searchConfiguration
        Task {
            let result: SearchCheck
            do {
                let count = try await WebSearchTool.check(configuration)
                result = count > 0
                    ? .works : .failed(String(localized: "Сервис ответил, но ничего не нашёл."))
            } catch {
                result = .failed(error.localizedDescription)
            }
            // The answer is about what was checked, not what is typed now.
            if draft == checked, configuration == model.searchConfiguration { check = result }
        }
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

        switch model.searchConfiguration.provider {
        case .tavily: keyRow
        case .searXNG: serverRow
        case .wikipedia, .duckDuckGo: EmptyView()
        }

        if model.searchConfiguration.provider.filtersResults {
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
    }

    private var keyRow: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SettingsRowLabel(
                        title: String(localized: "Ключ Tavily"),
                        help: SettingsHelp(
                            title: String(localized: "Ключ Tavily"),
                            text: String(
                                localized: "Зарегистрируйтесь на tavily.com, скопируйте ключ и вставьте его сюда. Он хранится в связке ключей этого устройства и уходит только в Tavily. Сервис видит ваши запросы и может использовать их, чтобы улучшать поиск."
                            )
                        )
                    )
                    Spacer(minLength: 8)
                    Link(String(localized: "Получить ключ"), destination: TavilySearch.signUpURL)
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textPrimary)
                        .underline()
                        .buttonStyle(.lamText)
                }

                SecureField("tvly-…", text: $draft.tavilyKey)
                    .textFieldStyle(.plain)
                    .font(LAMFont.code)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .lamField()
                    .accessibilityLabel(String(localized: "Ключ Tavily"))

                if draft.tavilyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    LAMBanner(
                        role: .info,
                        message: String(localized: "Пока ключа нет, поиск идёт по Википедии."),
                        style: .inline)
                } else {
                    checkRow
                }
            }
            .opacity(model.networkToolsEnabled ? 1 : LAMOpacity.disabled)
            .disabled(!model.networkToolsEnabled)
        }
    }

    /// One real search, so a wrong key or a closed server shows here and not
    /// in the middle of an answer.
    private var checkRow: some View {
        LAMAdaptiveStack(alignment: .center) {
            switch check {
            case .idle, .running:
                EmptyView()
            case .works:
                LAMBanner(
                    role: .success, message: String(localized: "Поиск работает."), style: .inline)
            case .failed(let message):
                LAMBanner(role: .warning, message: message, style: .inline)
            }
            Spacer(minLength: 0)
            Button {
                runCheck()
            } label: {
                if check == .running {
                    LAMActivityDots(
                        dotCount: 3, diameter: 2.5, spacing: 2.5, active: true,
                        tint: LAMColor.textSecondary)
                    .accessibilityLabel(String(localized: "Проверяем поиск"))
                } else {
                    Text(String(localized: "Проверить"))
                }
            }
            .buttonStyle(LAMSecondaryButtonStyle())
            .disabled(check == .running)
        }
    }

    private var serverRow: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRowLabel(
                    title: String(localized: "Адрес инстанса"),
                    help: SettingsHelp(
                        title: String(localized: "Адрес инстанса"),
                        text: String(
                            localized: "Сервер SearXNG с адресом HTTPS, у которого включён формат JSON. Адреса домашней сети приложение не открывает."
                        )
                    )
                )

                TextField("https://searx.example.org", text: $draft.searXNGBaseURL)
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
                } else {
                    checkRow
                }
            }
            .opacity(model.networkToolsEnabled ? 1 : LAMOpacity.disabled)
            .disabled(!model.networkToolsEnabled)
        }
    }

    private var privacyNote: some View {
        SettingsFootnote(
            text: String(
                localized: "Поисковый запрос уходит выбранному сервису, а найденные страницы приложение открывает само."
            ) + " " + String(localized: "Модель, история и изображения остаются на устройстве.")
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
                check = .idle
            }
        )
    }

    private var searxngValidation: String? {
        let trimmed = draft.searXNGBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Пока адреса нет, поиск идёт по Википедии.") }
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

    #Preview("Сеть, ключ Tavily") {
        let model = ChatModel.preview()
        // Set directly: `updateSearchConfiguration` would save it.
        model.searchConfiguration.provider = .tavily
        model.searchConfiguration.tavilyKey = "tvly-preview"
        return NavigationStack { SettingsToolsView(model: model) }
            .frame(width: 600, height: 720)
    }
#endif
