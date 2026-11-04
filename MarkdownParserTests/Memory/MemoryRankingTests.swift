import Foundation
import Testing

@testable import LamoMLX

struct MemoryRankerTests {
    private func memory(
        _ text: String,
        kind: MemoryKind = .semantic,
        importance: Double = 0.5,
        confidence: Double = 0.7,
        pinned: Bool = false,
        updated: Date = Date()
    ) -> MemoryItem {
        MemoryItem(
            kind: kind,
            text: text,
            importance: importance,
            confidence: confidence,
            userPinned: pinned,
            updatedAt: updated)
    }

    @Test func semanticSimilarityOutranksUnrelatedMemory() {
        let relevant = memory("Пользователь любит краткие ответы", importance: 0.8)
        let unrelated = memory("Обсуждали погоду в Москве")
        let query: [Float] = [1, 0]
        let vectors: [UUID: [Float]] = [
            relevant.id: [0.99, 0.01],
            unrelated.id: [0, 1],
        ]
        let ranked = MemoryRanker().rank(
            query: "краткие ответы",
            memories: [unrelated, relevant],
            vectors: vectors,
            queryVector: query,
            keywordScores: [
                relevant.id: -5,
                unrelated.id: -0.1,
            ],
            mode: .embeddingGemma)

        #expect(ranked.first?.memory.id == relevant.id)
        #expect(ranked.count >= 1)
    }

    @Test func pinnedBreaksATieAndReviewIsPenalized() {
        let pinned = memory("Факт", pinned: true)
        let normal = memory("Факт")
        let ranked = MemoryRanker().rank(
            query: "факт",
            memories: [normal, pinned],
            vectors: [:],
            queryVector: nil,
            keywordScores: [pinned.id: -1, normal.id: -1],
            mode: .keywordOnly)
        #expect(ranked.first?.memory.id == pinned.id)

        let review = MemoryItem(
            kind: .semantic, text: "Спорный факт", needsReview: true)
        let clean = MemoryItem(kind: .semantic, text: "Чистый факт")
        let reviewRanked = MemoryRanker().rank(
            query: "факт",
            memories: [review, clean],
            vectors: [:],
            queryVector: nil,
            keywordScores: [review.id: -1, clean.id: -1],
            mode: .keywordOnly)
        #expect(reviewRanked.first?.memory.id == clean.id)
    }

    @Test func expiredAndArchivedMemoriesNeverRank() {
        let expired = MemoryItem(
            kind: .semantic, text: "Старый факт",
            expiresAt: Date().addingTimeInterval(-60))
        var archived = MemoryItem(kind: .semantic, text: "Архив")
        archived.status = .archived
        let ranked = MemoryRanker().rank(
            query: "факт",
            memories: [expired, archived],
            vectors: [:],
            queryVector: nil,
            keywordScores: [expired.id: -10, archived.id: -10],
            mode: .keywordOnly)
        #expect(ranked.isEmpty)
    }
}

struct MemoryContextBuilderTests {
    @Test func fitsTheBudgetByDroppingWholeMemories() {
        let items = (0..<10).map { index in
            RankedMemory(
                memory: MemoryItem(
                    kind: .semantic,
                    text: String(repeating: "факт \(index). ", count: 20),
                    importance: 0.9,
                    confidence: 0.9),
                score: 1,
                semantic: 1)
        }
        let block = MemoryContextBuilder.build(items, budgetTokens: 150)
        #expect(block != nil)
        #expect(MemoryContextBuilder.estimatedTokens(block!) <= 150)
        #expect(block?.contains("[КОНЕЦ КОНТЕКСТА ПАМЯТИ]") == true)
    }

    @Test func longMemoryIsCutAtASentenceBoundary() {
        let text = String(repeating: "Первое предложение. ", count: 80)
        let shortened = MemoryContextBuilder.truncated(text, maxTokens: 40)
        #expect(MemoryContextBuilder.estimatedTokens(shortened) <= 50)
        #expect(shortened.hasSuffix(".") || shortened.hasSuffix("…"))
    }

    @Test func emptyInputProducesNoBlock() {
        #expect(MemoryContextBuilder.build([], budgetTokens: 500) == nil)
        #expect(MemoryContextBuilder.build([], budgetTokens: 0) == nil)
    }
}

struct MemorySettingsTests {
    @Test func defaultsAreOffAndSanitizeBadValues() {
        let defaults = MemorySettings.defaults
        #expect(defaults.isEnabled == false)
        #expect(defaults.autoExtraction == false)

        var invalid = defaults
        invalid.maxActiveMemories = 7
        invalid.retrievalTokenBudget = 99_999
        invalid.retentionDays = 13
        invalid.embeddingDimensions = 64
        invalid.embeddingModelID = "  "
        let sanitized = invalid.sanitized()
        #expect(sanitized.maxActiveMemories == 2_000)
        #expect(sanitized.retrievalTokenBudget == 2_000)
        #expect(sanitized.retentionDays == 180)
        #expect(sanitized.embeddingDimensions == 768)
        #expect(sanitized.embeddingModelID == MemoryEmbeddingModel.repositoryID)
    }

    @Test func oldPayloadUsesDefaultsForKeyNotYetPresent() throws {
        let data = try JSONEncoder().encode(["isEnabled": true])
        let decoded = try JSONDecoder().decode(MemorySettings.self, from: data)
        #expect(decoded.isEnabled)
        #expect(decoded.autoExtraction == false)
        #expect(decoded.embeddingDimensions == 768)
    }

    @Test func perChatOverrideBeatsGlobalSetting() {
        let settings = MemorySettings(
            isEnabled: true, autoExtraction: true, semanticRetrieval: true,
            naturalLanguageFallback: true, maxActiveMemories: 2_000,
            retrievalTokenBudget: 500, retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768)
        var conversation = StoredConversation(title: "Работа")
        #expect(settings.isEnabled(for: conversation))
        conversation.memoryEnabled = false
        #expect(!settings.isEnabled(for: conversation))
    }

    @Test func disabledGlobalSwitchWinsOverChatOverride() {
        var settings = MemorySettings.defaults
        settings.isEnabled = false
        var conversation = StoredConversation(title: "Личный")
        conversation.memoryEnabled = true
        #expect(!settings.isEnabled(for: conversation))
    }
}
