import Foundation

/// User-selected search backend. DuckDuckGo works without setup; SearXNG is an
/// opt-in endpoint for people who run or trust a public instance.
nonisolated struct SearchConfiguration: Codable, Equatable, Sendable {
    nonisolated enum Provider: String, Codable, CaseIterable, Sendable {
        case duckDuckGo
        case searXNG

        static var available: [Provider] {
            offersDuckDuckGo ? allCases : [.searXNG]
        }

        var title: String {
            switch self {
            case .duckDuckGo: "DuckDuckGo"
            case .searXNG: "SearXNG"
            }
        }

        var note: String {
            switch self {
            case .duckDuckGo: String(localized: "Без настройки и ключей")
            case .searXNG: String(localized: "Нужен публичный HTTPS-инстанс")
            }
        }
    }

    var provider: Provider
    var searXNGBaseURL: String
    var safeSearch: Bool

    static let storageKey = "searchConfiguration.v1"

    /// DuckDuckGo has no API for apps, so the tool reads its results page, and
    /// App Review (5.2.2) wants the service's permission for that. Release
    /// builds are compiled with `APP_STORE` and search only through the
    /// user's own SearXNG.
    #if APP_STORE
        static let offersDuckDuckGo = false
    #else
        static let offersDuckDuckGo = true
    #endif

    static let defaults = SearchConfiguration(
        provider: offersDuckDuckGo ? .duckDuckGo : .searXNG,
        searXNGBaseURL: "",
        safeSearch: false
    )

    var sanitized: SearchConfiguration { sanitized(offersDuckDuckGo: Self.offersDuckDuckGo) }

    func sanitized(offersDuckDuckGo: Bool) -> SearchConfiguration {
        var copy = self
        if !offersDuckDuckGo { copy.provider = .searXNG }
        copy.searXNGBaseURL = searXNGBaseURL.trimmingCharacters(
            in: .whitespacesAndNewlines)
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

    var isConfigured: Bool {
        provider == .duckDuckGo || searXNGURL != nil
    }

    /// The service's name, or a note that the model cannot search.
    var statusTitle: String {
        isConfigured ? provider.title : String(localized: "Без поиска")
    }

    static func load(defaults: UserDefaults = .standard) -> SearchConfiguration {
        guard let data = defaults.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else {
            return .defaults
        }
        return decoded.sanitized
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(sanitized) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
