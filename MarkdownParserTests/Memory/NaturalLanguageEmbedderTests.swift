import Foundation
import NaturalLanguage
import Testing

@testable import LamoMLX

struct NaturalLanguageEmbedderTests {
    @Test func routesMixedRussianTextToCyrillic() {
        #expect(
            NaturalLanguageEmbedder.language(
                for: "Пользователь обсуждал MLX и локальный инференс") == .russian)
        #expect(
            NaturalLanguageEmbedder.language(for: "The user prefers concise answers")
                == .english)
        #expect(NaturalLanguageEmbedder.language(for: "   ") == nil)
    }

    @Test func installedModelsHaveUniqueIdentities() {
        let models = NaturalLanguageEmbedder.availableModels()
        #expect(Set(models.map(\.id)).count == models.count)
        #expect(models.allSatisfy { $0.dimension > 0 && $0.maximumSequenceLength > 0 })
    }

    @Test func embeddingsArePooledAndNormalized() async throws {
        guard NaturalLanguageEmbedder.model(for: .russian) != nil else { return }
        let embeddings = await NaturalLanguageEmbedder.shared.embed([
            "Пользователь предпочитает краткие ответы",
            "   ",
        ])
        #expect(embeddings.count == 2)
        let first = try #require(
            embeddings.first ?? nil,
            "NaturalLanguage assets exist but embedding failed")
        #expect(first.vector.count == first.model.dimension)
        let norm = sqrt(first.vector.reduce(0) { $0 + $1 * $1 })
        #expect(abs(norm - 1) < 0.001)
        #expect(embeddings[1] == nil)
    }

    /// Raw mean-pooled vectors are anisotropic; this checks the centering
    /// transform that retrieval applies before using the shared cosine floor.
    @Test func centeringSeparatesRelatedTextFromUnrelatedText() async throws {
        guard NaturalLanguageEmbedder.model(for: .russian) != nil else { return }
        let texts = [
            "Пользователь предпочитает краткие ответы",
            "Проект использует MLX для локального инференса",
            "Обсуждали локальный инференс на устройстве",
            "Пользователь работает над iOS-приложением",
            "Встреча с командой перенесена на пятницу",
            "Пользователь любит тёмную тему",
            "Сервер развёрнут в европейском регионе",
            "Пользователь любит короткие ответы",
            "Запуск модели без сервера",
            "Пользователь работает над приложением для iPhone",
        ]
        let embeddings = await NaturalLanguageEmbedder.shared.embed(texts)
        let vectors = embeddings.compactMap { $0?.vector }
        try #require(vectors.count == texts.count)
        let centroid = try #require(MemoryVectorCodec.centroid(vectors))
        let firstVector = try #require(vectors.first)
        let secondVector = try #require(vectors.dropFirst().first)
        let relatedBVector = try #require(vectors.dropFirst(7).first)
        let relatedA = try #require(
            MemoryVectorCodec.centered(firstVector, centroid: centroid))
        let relatedB = try #require(
            MemoryVectorCodec.centered(relatedBVector, centroid: centroid))
        let unrelatedA = try #require(
            MemoryVectorCodec.centered(firstVector, centroid: centroid))
        let unrelatedB = try #require(
            MemoryVectorCodec.centered(secondVector, centroid: centroid))

        let related = MemoryVectorCodec.cosine(relatedA, relatedB)
        let unrelated = MemoryVectorCodec.cosine(unrelatedA, unrelatedB)
        #expect(related > 0.5)
        #expect(unrelated < 0.2)
        #expect(related > unrelated + 0.3)
    }

    @Test func activeNaturalLanguageSpacesCoexistPerScriptModel() async throws {
        let store = try MemoryStore.inMemory()
        let item = MemoryItem(kind: .semantic, text: "Факт")
        try await store.insert(item, sources: [])
        let latin = try await store.beginSpace(
            provider: .naturalLanguage, modelID: "latin", dim: 4,
            version: NaturalLanguageEmbedder.spaceVersion)
        let cyrillic = try await store.beginSpace(
            provider: .naturalLanguage, modelID: "cyrillic", dim: 4,
            version: NaturalLanguageEmbedder.spaceVersion)
        try await store.storeEmbedding(
            memoryID: item.id, space: latin, vector: [1, 0, 0, 0])
        try await store.storeEmbedding(
            memoryID: item.id, space: cyrillic, vector: [0, 1, 0, 0])

        #expect(try await store.activateSpace(latin, requireComplete: false))
        #expect(try await store.activateSpace(cyrillic, requireComplete: false))
        #expect(
            try await store.activeSpace(
                for: .naturalLanguage, modelID: "latin")?.status == .active)
        #expect(
            try await store.activeSpace(
                for: .naturalLanguage, modelID: "cyrillic")?.status == .active)
    }
}
