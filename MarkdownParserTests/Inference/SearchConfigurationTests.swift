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

    @Test func duckDuckGoNeedsNoEndpoint() {
        #expect(SearchConfiguration.defaults.isConfigured)
        #expect(SearchConfiguration.defaults.provider == .duckDuckGo)
    }
}
