import SwiftUI

/// Network tools, automatic link reading and the optional search backend.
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
            VStack(spacing: 12) {
                toolsCard
                searchCard
                privacyCard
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

    private var toolsCard: some View {
        SettingsCard(
            title: String(localized: "Инструменты"),
            icon: "network",
            subtitle: model.networkToolsEnabled ? String(localized: "Включены") : String(localized: "Выключены")
        ) {
            Toggle(String(localized: "Разрешить сетевые инструменты"), isOn: toolsBinding)
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)

            Text(
                String(localized: "Поиск, чтение ссылок и погода. Без этого приложение работает полностью офлайн.")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Toggle(String(localized: "Автоматически читать ссылки"), isOn: autoReadBinding)
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!model.networkToolsEnabled)

            Text(
                String(localized: "Первая ссылка из сообщения открывается до ответа. Если выключено, модель может открыть её сама.")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var searchCard: some View {
        SettingsCard(
            title: String(localized: "Поиск"),
            icon: "magnifyingglass",
            subtitle: model.searchConfiguration.provider.title
        ) {
            HStack {
                Text(String(localized: "Сервис"))
                Spacer(minLength: 8)
                Picker(String(localized: "Сервис"), selection: providerBinding) {
                    ForEach(SearchConfiguration.Provider.allCases, id: \.self) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .font(LAMFont.body(14))

            Text(model.searchConfiguration.provider.note)
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)

            if model.searchConfiguration.provider == .searXNG {
                LAMDivider()

                TextField(
                    "https://searx.example.org",
                    text: $searxngDraft
                )
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                #endif

                if let searxngValidation {
                    Label(searxngValidation, systemImage: "exclamationmark")
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.warning)
                } else {
                    Text(
                        String(localized: "Публичный HTTPS-инстанс с включённым JSON API. Локальные адреса блокируются защитой сети.")
                    )
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                }
            }

            LAMDivider()

            Toggle(String(localized: "Строгая фильтрация выдачи"), isOn: safeSearchBinding)
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!model.networkToolsEnabled)
        }
    }

    private var privacyCard: some View {
        SettingsCard(
            title: String(localized: "Приватность"),
            icon: "hand.raised",
            subtitle: nil
        ) {
            Text(
                String(localized: "Поисковые запросы и адреса открытых страниц уходят выбранному сервису. ")
                + String(localized: "Модель, история и изображения остаются на устройстве.")
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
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
        guard !trimmed.isEmpty else { return String(localized: "Укажи адрес инстанса.") }
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https" else {
            return String(localized: "Нужен адрес вида https://…")
        }
        guard NetworkSafety.isAllowed(url) else {
            return String(localized: "Адрес отклонён: локальные и служебные хосты запрещены.")
        }
        return nil
    }
}
