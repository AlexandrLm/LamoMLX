import Foundation
import Testing

@testable import LamoMLX

struct MemorySettingsTests {
    @Test func defaultsAndSanitizeBadValues() {
        let defaults = MemorySettings.defaults
        #expect(defaults.maxActiveMemories == 2_000)
        #expect(defaults.retentionDays == 180)
        #expect(defaults.embeddingDimensions == 768)

        var invalid = defaults
        invalid.maxActiveMemories = 7
        invalid.retentionDays = 13
        invalid.embeddingDimensions = 64
        invalid.embeddingModelID = "  "
        let sanitized = invalid.sanitized()
        #expect(sanitized.maxActiveMemories == 2_000)
        #expect(sanitized.retentionDays == 180)
        #expect(sanitized.embeddingDimensions == 768)
        #expect(sanitized.embeddingModelID == MemoryEmbeddingModel.repositoryID)
    }

    @Test func oldPayloadUsesDefaultsForKeyNotYetPresent() throws {
        let data = try JSONEncoder().encode(["isEnabled": true])
        let decoded = try JSONDecoder().decode(MemorySettings.self, from: data)
        #expect(decoded.maxActiveMemories == 2_000)
        #expect(decoded.retentionDays == 180)
        #expect(decoded.embeddingDimensions == 768)
        #expect(decoded.embeddingModelID == MemoryEmbeddingModel.repositoryID)
    }

    @Test func roundTripKeepsStorageOptions() throws {
        let settings = MemorySettings(
            maxActiveMemories: 5_000,
            retentionDays: 0,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 512)
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(MemorySettings.self, from: data)
        #expect(decoded == settings)
    }
}
