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
        #expect(configuration.isConfigured)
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
        #expect(!plaintext.isConfigured)
        #expect(!local.isConfigured)
    }

    /// The App Store build: a saved DuckDuckGo choice turns into SearXNG, and
    /// without an address the model gets no search tool.
    @Test func withoutDuckDuckGoSearchNeedsAnEndpoint() {
        let saved = SearchConfiguration(provider: .duckDuckGo, searXNGBaseURL: "", safeSearch: true)
        let configuration = saved.sanitized(offersDuckDuckGo: false)
        #expect(configuration.provider == .searXNG)
        #expect(configuration.safeSearch)
        #expect(!configuration.isConfigured)
        #expect(saved.sanitized(offersDuckDuckGo: true) == saved)

        let text = PromptComposition.toolSchemaText(network: true, search: false)
        #expect(!text.contains(AgentToolName.webSearch.rawValue))
        #expect(text.contains(AgentToolName.openLink.rawValue))
        #expect(PromptComposition.toolSchemas(network: true, search: false).count == 2)
        #expect(PromptComposition.toolSchemas(network: false, search: true).isEmpty)
    }

    @Test func duckDuckGoNeedsNoEndpoint() {
        #expect(SearchConfiguration.defaults.isConfigured)
        #expect(SearchConfiguration.defaults.provider == .duckDuckGo)
    }
}
