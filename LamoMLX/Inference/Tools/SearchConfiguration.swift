import Foundation

/// User-selected search backend. DuckDuckGo works without setup; SearXNG is an
/// opt-in endpoint for people who run or trust a public instance.
nonisolated struct SearchConfiguration: Codable, Equatable, Sendable {
    nonisolated enum Provider: String, Codable, CaseIterable, Sendable {
        case duckDuckGo
        case searXNG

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

    static let defaults = SearchConfiguration(
        provider: .duckDuckGo,
        searXNGBaseURL: "",
        safeSearch: false
    )

    var sanitized: SearchConfiguration {
        var copy = self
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
