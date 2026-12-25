import Foundation

/// Where the model searches. Wikipedia needs no setup and is the default. The
/// whole web takes the user's own Tavily key or their own SearXNG server.
nonisolated struct SearchConfiguration: Codable, Equatable, Sendable {
    nonisolated enum Provider: String, Codable, CaseIterable, Sendable {
        case wikipedia
        case tavily
        case searXNG
        case duckDuckGo

        static var available: [Provider] {
            offersDuckDuckGo ? allCases : allCases.filter { $0 != .duckDuckGo }
        }

        var title: String {
            switch self {
            case .wikipedia: String(localized: "Википедия")
            case .tavily: "Tavily"
            case .searXNG: "SearXNG"
            case .duckDuckGo: "DuckDuckGo"
            }
        }

        var note: String {
            switch self {
            case .wikipedia:
                String(localized: "Работает сразу, без ключей и регистрации. Хватает для фактов, людей, мест и событий, но цен и местных новостей там нет.")
            case .tavily:
                String(localized: "Ищет по всему интернету. Нужен ваш ключ с tavily.com: 1000 поисков в месяц бесплатно, карта не нужна.")
            case .searXNG:
                String(localized: "Ищет по всему интернету через сервер, которому вы доверяете. Нужен адрес HTTPS с включённым JSON API.")
            case .duckDuckGo:
                String(localized: "Ищет по всему интернету без настройки. Есть только в отладочной сборке.")
            }
        }

        /// Wikipedia has nothing to filter.
        var filtersResults: Bool { self != .wikipedia }
    }

    var provider: Provider
    var searXNGBaseURL: String
    var safeSearch: Bool
    /// Lives in the keychain (`SecretStore`), so it is left out of `CodingKeys`.
    var tavilyKey = ""

    private enum CodingKeys: String, CodingKey {
        case provider, searXNGBaseURL, safeSearch
    }

    static let storageKey = "searchConfiguration.v1"
    static let tavilyKeyName = "tavilyKey"

    /// DuckDuckGo has no API for apps, so the tool reads its results page, and
    /// App Review (5.2.2) wants the service's permission for that. Release
    /// builds are compiled with `APP_STORE` and leave it out.
    #if APP_STORE
        static let offersDuckDuckGo = false
    #else
        static let offersDuckDuckGo = true
    #endif

    static let defaults = SearchConfiguration(
        provider: offersDuckDuckGo ? .duckDuckGo : .wikipedia,
        searXNGBaseURL: "",
        safeSearch: false
    )

    var sanitized: SearchConfiguration { sanitized(offersDuckDuckGo: Self.offersDuckDuckGo) }

    func sanitized(offersDuckDuckGo: Bool) -> SearchConfiguration {
        var copy = self
        if !offersDuckDuckGo, provider == .duckDuckGo { copy.provider = .wikipedia }
        copy.searXNGBaseURL = searXNGBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.tavilyKey = tavilyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    /// A public HTTPS endpoint. Local and plaintext addresses are rejected:
    /// the same `NetworkSafety` rules protect every network tool.
    var searXNGURL: URL? {
        let trimmed = searXNGBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            var components = URLComponents(string: trimmed),
            components.scheme?.lowercased() == "https",
            let url = components.url,
            NetworkSafety.isAllowed(url)
        else { return nil }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// The chosen service has everything it needs.
    var isComplete: Bool {
        switch provider {
        case .wikipedia, .duckDuckGo: true
        case .tavily: !tavilyKey.isEmpty
        case .searXNG: searXNGURL != nil
        }
    }

    /// The service that answers. Until the chosen one is set up, searches go
    /// to Wikipedia, so the model is never left without search.
    var active: Provider { isComplete ? provider : .wikipedia }

    static func load(
        defaults: UserDefaults = .standard, secrets: SecretStore = .keychain
    ) -> SearchConfiguration {
        var configuration = Self.defaults
        if let data = defaults.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(Self.self, from: data)
        {
            configuration = decoded
        }
        configuration.tavilyKey = secrets.read(tavilyKeyName) ?? ""
        return configuration.sanitized
    }

    func save(defaults: UserDefaults = .standard, secrets: SecretStore = .keychain) {
        let configuration = sanitized
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Self.storageKey)
        }
        if (secrets.read(Self.tavilyKeyName) ?? "") != configuration.tavilyKey {
            secrets.write(configuration.tavilyKey, Self.tavilyKeyName)
        }
    }
}
