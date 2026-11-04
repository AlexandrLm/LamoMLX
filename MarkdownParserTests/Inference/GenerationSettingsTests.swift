import Foundation
import Testing

@testable import LamoMLX

struct GenerationSettingsTests {
    @Test func legacyPayloadUsesDefaultSystemPrompt() throws {
        let json = """
            {
              "temperature": 0.2,
              "topP": 1,
              "topK": 40,
              "repetitionPenalty": 1.1,
              "maxTokens": 1024,
              "contextTokens": 8192
            }
            """
        let decoded = try JSONDecoder().decode(
            GenerationSettings.self,
            from: Data(json.utf8)
        )

        #expect(decoded.systemPrompt == ModelCatalog.systemPrompt)
        #expect(decoded.temperature == 0.2)
        #expect(decoded.contextTokens == 8192)
    }

    @Test func systemPromptRoundTrips() throws {
        var settings = GenerationSettings.defaults
        settings.systemPrompt = "Отвечай как пират."

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(GenerationSettings.self, from: data)

        #expect(decoded == settings)
    }

    @Test func blankPromptIsOmitted() {
        var settings = GenerationSettings.defaults
        settings.systemPrompt = " \n\t "

        #expect(settings.effectiveSystemPrompt == nil)
    }

    @Test func outputBudgetKeepsTheDefault() {
        #expect(GenerationSettings.defaults.sanitized() == GenerationSettings.defaults)
    }

    @Test func outputBudgetCannotExceedContext() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 4096
        settings.maxTokens = 4096

        #expect(settings.sanitized().maxTokens == 3072)
    }

    @Test func outputBudgetIsCappedAtTheCeiling() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 131_072
        settings.maxTokens = 100_000

        #expect(settings.sanitized().maxTokens == 32_768)
    }

    @Test func invalidContextResetsTheOutputBudget() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 1_000
        settings.maxTokens = 32_768

        let sanitized = settings.sanitized()

        #expect(sanitized.contextTokens == ModelCatalog.defaultContextTokens)
        #expect(sanitized.maxTokens == 7168)
    }
}
