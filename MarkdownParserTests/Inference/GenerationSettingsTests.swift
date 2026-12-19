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

    @Test func outputBudgetCanUseTheWholeContext() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 4096
        settings.maxTokens = 4096

        #expect(settings.sanitized().maxTokens == 4096)

        settings.maxTokens = 8192
        #expect(settings.sanitized().maxTokens == 4096)
    }

    @Test func outputBudgetHasNoSmallCeiling() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 131_072
        settings.maxTokens = 100_000

        #expect(settings.sanitized().maxTokens == 100_000)

        settings.maxTokens = 1_000_000
        #expect(settings.sanitized().maxTokens == 131_072)
    }

    @Test func invalidContextResetsTheOutputBudget() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 1_000
        settings.maxTokens = 32_768

        let sanitized = settings.sanitized()

        #expect(sanitized.contextTokens == ModelCatalog.defaultContextTokens)
        #expect(sanitized.maxTokens == 8192)
    }

    @Test func samplingPresetsFollowModelCards() {
        let expected: [(ModelVariant, ModelSamplingPreset)] = [
            (.fourBit, ModelSamplingPreset(temperature: 0.1, topP: 1.0, topK: 50, repetitionPenalty: 1.1)),
            (.visionOptiQ4Bit, ModelSamplingPreset(temperature: 0.1, topP: 1.0, topK: 50, repetitionPenalty: 1.1)),
            (.qwen35FourB4Bit, ModelSamplingPreset(temperature: 1.0, topP: 0.95, topK: 20, repetitionPenalty: 1.0)),
            (.qwen35TwoB4Bit, ModelSamplingPreset(temperature: 0.6, topP: 0.95, topK: 20, repetitionPenalty: 1.0)),
            (.miniCPM5OneB4Bit, ModelSamplingPreset(temperature: 0.9, topP: 0.95, topK: 0, repetitionPenalty: 1.0)),
            (.miniCPM5TwoB4Bit, ModelSamplingPreset(temperature: 1.0, topP: 0.95, topK: 0, repetitionPenalty: 1.0)),
            (.sparkFourB4Bit, ModelSamplingPreset(temperature: 1.0, topP: 0.95, topK: 0, repetitionPenalty: 1.0)),
            (.sparkOnePointSevenB4Bit, ModelSamplingPreset(temperature: 1.0, topP: 0.95, topK: 0, repetitionPenalty: 1.0)),
            (.nanbeigeThreeB4Bit, ModelSamplingPreset(temperature: 0.6, topP: 0.95, topK: 20, repetitionPenalty: 1.0)),
        ]
        for (variant, preset) in expected {
            #expect(variant.recommendedSampling == preset)
            #expect(!variant.samplingRecommendationNote.isEmpty)
        }
        for family in ModelCatalog.families {
            let preset = family.variants[0].recommendedSampling
            #expect(family.variants.allSatisfy { $0.recommendedSampling == preset })
        }
    }

    @Test func adaptedSettingsAdoptsModelRecommendationWithoutTouchingUserEdits() {
        let huge = 1 << 40
        let mini = ModelVariant.miniCPM5TwoB4Bit.adaptedSettings(
            .defaults, physicalMemory: huge)
        #expect(
            mini.matchesSampling(ModelVariant.miniCPM5TwoB4Bit.recommendedSampling))

        let qwen = ModelVariant.qwen35FourB4Bit.adaptedSettings(
            mini, physicalMemory: huge)
        #expect(
            qwen.matchesSampling(ModelVariant.qwen35FourB4Bit.recommendedSampling))

        var custom = GenerationSettings.defaults
        custom.temperature = 0.7
        custom.topP = 0.8
        custom.topK = 40
        custom.repetitionPenalty = 1.2
        let kept = ModelVariant.qwen35FourB4Bit.adaptedSettings(
            custom, physicalMemory: huge)
        #expect(kept.temperature == custom.temperature)
        #expect(kept.topP == custom.topP)
        #expect(kept.topK == custom.topK)
        #expect(kept.repetitionPenalty == custom.repetitionPenalty)

        // Greedy sampling is not a catalog recommendation and stays.
        var greedy = GenerationSettings.defaults
        greedy.temperature = 0
        greedy.topP = 1
        greedy.topK = 1
        greedy.repetitionPenalty = 1
        let adapted = ModelVariant.nanbeigeThreeB4Bit.adaptedSettings(
            greedy, physicalMemory: huge)
        #expect(adapted.matchesSampling(greedy))
    }

    @Test func recommendedSettingsFollowModelAndMemory() {
        let huge = 1 << 40
        let recommended = ModelVariant.nanbeigeThreeB4Bit.recommendedSettings(
            physicalMemory: huge)
        #expect(
            recommended.matchesSampling(ModelVariant.nanbeigeThreeB4Bit.recommendedSampling))
        #expect(recommended.contextTokens == ModelCatalog.defaultContextTokens)
        #expect(recommended.maxTokens == GenerationSettings.defaults.maxTokens)
        #expect(recommended.systemPrompt == ModelCatalog.englishSystemPrompt)
        #expect(
            !GenerationDraft.isCustomized(
                recommended, for: .nanbeigeThreeB4Bit, physicalMemory: huge))
        #expect(
            GenerationDraft.isRecommendedSampling(
                recommended, for: .nanbeigeThreeB4Bit))

        var changed = recommended
        changed.temperature = 0.7
        #expect(
            GenerationDraft.isCustomized(
                changed, for: .nanbeigeThreeB4Bit, physicalMemory: huge))

        let tight = ModelVariant.nanbeigeThreeB4Bit.recommendedSettings(
            physicalMemory: 7 << 30)
        #expect(tight.contextTokens == 4_096)
        #expect(tight.maxTokens == 4_096)
    }

    @Test func longContextCompressionDefaultsOnForLegacyPayloads() throws {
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
            GenerationSettings.self, from: Data(json.utf8))
        #expect(decoded.compressLongContext)
    }

    @Test func turningCompressionOffRoundTripsAndCountsAsCustom() throws {
        let huge = 1 << 40
        var settings = ModelVariant.nanbeigeThreeB4Bit.recommendedSettings(physicalMemory: huge)
        #expect(settings.compressLongContext)
        #expect(
            !GenerationDraft.isCustomized(
                settings, for: .nanbeigeThreeB4Bit, physicalMemory: huge))

        settings.compressLongContext = false
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(GenerationSettings.self, from: data)
        #expect(!decoded.compressLongContext)
        #expect(
            GenerationDraft.isCustomized(
                decoded, for: .nanbeigeThreeB4Bit, physicalMemory: huge))
    }

    @Test func memoryBudgetCapsWeightsAndKVCache() {
        let eightGB = 8 << 30
        #expect(
            GenerationMemoryBudget.limitBytes(
                physicalMemory: 8_000_000_000, fraction: 0.5) == 4_000_000_000)
        #expect(
            GenerationMemoryBudget.limitBytes(physicalMemory: 0) == 0)
        #expect(
            GenerationMemoryBudget.usedBytes(
                weightsBytes: 100, geometry: .nanbeigeThreeB, contextTokens: 8192)
                == 100 + 44 * 4096 * 8192)
        #expect(
            !GenerationMemoryBudget.fits(
                weightsBytes: 3_000_000_000, geometry: .nanbeigeThreeB,
                contextTokens: 262_144, physicalMemory: eightGB, fraction: 0.5))
        #expect(
            GenerationMemoryBudget.fits(
                weightsBytes: 600_000_000, geometry: .miniCPM5OneB,
                contextTokens: 8192, physicalMemory: eightGB, fraction: 0.5))
    }
}
