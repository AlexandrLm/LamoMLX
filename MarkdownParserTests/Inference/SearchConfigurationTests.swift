import Foundation
import Testing

@testable import LamoMLX

struct SearchConfigurationTests {
    @Test func publicHTTPSInstanceIsAccepted() throws {
        let configuration = SearchConfiguration(
            provider: .searXNG,
            searXNGBaseURL: "  https://searx.example.org/  ",
            safeSearch: false
        ).sanitized

        #expect(configuration.searXNGBaseURL == "https://searx.example.org/")
        #expect(configuration.searXNGURL?.absoluteString == "https://searx.example.org/")
        #expect(configuration.active == .searXNG)
    }

    @Test func localOrPlaintextInstancesAreRejected() {
        let plaintext = SearchConfiguration(
            provider: .searXNG,
            searXNGBaseURL: "http://searx.example.org",
            safeSearch: false
        )
        let local = SearchConfiguration(
            provider: .searXNG,
            searXNGBaseURL: "https://127.0.0.1",
            safeSearch: false
        )

        #expect(plaintext.searXNGURL == nil)
        #expect(local.searXNGURL == nil)
        #expect(plaintext.active == .wikipedia)
        #expect(local.active == .wikipedia)
    }

    /// The App Store build has no DuckDuckGo: a saved choice turns into
    /// Wikipedia, and the model still has search.
    @Test func withoutDuckDuckGoSearchGoesToWikipedia() {
        let saved = SearchConfiguration(provider: .duckDuckGo, searXNGBaseURL: "", safeSearch: true)
        let configuration = saved.sanitized(offersDuckDuckGo: false)
        #expect(configuration.provider == .wikipedia)
        #expect(configuration.safeSearch)
        #expect(configuration.isComplete)
        #expect(saved.sanitized(offersDuckDuckGo: true) == saved)
    }

    @Test func untilTheKeyIsTypedSearchGoesToWikipedia() {
        var configuration = SearchConfiguration(
            provider: .tavily, searXNGBaseURL: "", safeSearch: false)
        #expect(!configuration.isComplete)
        #expect(configuration.active == .wikipedia)

        configuration.tavilyKey = " tvly-1 \n"
        #expect(configuration.sanitized.tavilyKey == "tvly-1")
        #expect(configuration.active == .tavily)
    }

    /// The key goes to the secret store and nowhere else.
    @Test func theKeyIsKeptOutOfTheSettings() throws {
        let defaults = UserDefaults.scratch()
        let secrets = SecretStore.memory()
        var configuration = SearchConfiguration(
            provider: .tavily, searXNGBaseURL: "", safeSearch: true)
        configuration.tavilyKey = "tvly-secret"
        configuration.save(defaults: defaults, secrets: secrets)

        let stored = try #require(defaults.data(forKey: SearchConfiguration.storageKey))
        #expect(!String(decoding: stored, as: UTF8.self).contains("tvly-secret"))
        #expect(SearchConfiguration.load(defaults: defaults, secrets: secrets) == configuration)

        configuration.tavilyKey = ""
        configuration.save(defaults: defaults, secrets: secrets)
        #expect(secrets.read(SearchConfiguration.tavilyKeyName) == nil)
    }

    /// Tests run inside the real app: other settings must not reach the
    /// user's keychain.
    @Test func scratchSettingsKeepKeysInMemory() {
        let name = "test-\(UUID().uuidString)"
        let first = SecretStore.matching(.scratch())
        first.write("value", name)
        #expect(first.read(name) == "value")
        #expect(SecretStore.matching(.scratch()).read(name) == nil)
    }

    @Test func theModelIsToldWhatTheServiceCovers() {
        let wikipedia = PromptComposition.toolSchemaText(network: true, search: .wikipedia)
        #expect(wikipedia.contains("Wikipedia articles"))
        #expect(!wikipedia.contains("freshness"))
        let web = PromptComposition.toolSchemaText(network: true, search: .tavily)
        #expect(!web.contains("Wikipedia"))
        #expect(web.contains("freshness"))
        #expect(PromptComposition.toolSchemas(network: false, search: .tavily).isEmpty)
    }
}
