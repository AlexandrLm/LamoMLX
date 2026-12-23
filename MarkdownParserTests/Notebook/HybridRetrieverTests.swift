import Foundation
import Testing

@testable import LamoMLX

/// Search over a real FTS index, without any model.
@Suite struct HybridRetrieverTests {
    /// Prefers the passage that contains a given word.
    private actor FakeReranker: PassageReranking {
        let favourite: String
        private(set) var queries: [String] = []
        private(set) var largestBatch = 0

        init(favourite: String) {
            self.favourite = favourite
        }

        func scores(query: String, passages: [String]) async throws -> [Double] {
            queries.append(query)
            largestBatch = max(largestBatch, passages.count)
            return passages.map { $0.contains(favourite) ? 0.95 : 0.05 }
        }
    }

    private struct Fixture {
        let directory: URL
        let source: NotebookSource
        let database: NotebookDatabase

        init(_ texts: [String]) throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("retriever-\(UUID().uuidString)", isDirectory: true)
            database = try NotebookDatabase(directory: directory)
            let notebook = Notebook(title: "Тест")
            try database.insert(notebook)
            source = NotebookSource(
                notebookID: notebook.id, kind: .markdown, title: "Документ", sha256: "x")
            try database.insert(source)
            try database.replaceDocument(
                sourceID: source.id, sourceTitle: "Документ", pages: [], blocks: [],
                sections: [],
                chunks: texts.enumerated().map { index, text in
                    SourceChunk(
                        ordinal: index, sectionOrdinal: index, kind: .text, text: text,
                        headingPath: "", pageFrom: nil, pageTo: nil, blockFrom: index,
                        blockTo: index + 1, tokens: 20, boxes: [])
                })
        }

        func retriever(_ reranker: (any PassageReranking)? = nil) -> HybridRetriever {
            HybridRetriever(
                database: database, vectorIndex: NotebookVectorIndex(database: database),
                embedder: NotebookEmbedder(usesGemma: false), reranker: reranker,
                usesVectors: false)
        }
    }

    @Test func findsThePassageAndRefusesAnotherTopic() async throws {
        let fixture = try Fixture([
            "Головной офис компании находится в Петрозаводске.",
            "Отпуск сотрудника длится двадцать восемь дней.",
        ])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let found = await fixture.retriever().retrieve(
            QueryAnalyzer.analyze("Где находится головной офис?"), sourceIDs: [fixture.source.id])
        #expect(found.isAnswerable)
        #expect(found.candidates.first?.chunk.text.contains("Петрозаводске") == true)

        let unrelated = await fixture.retriever().retrieve(
            QueryAnalyzer.analyze("Рецепт борща со сметаной"), sourceIDs: [fixture.source.id])
        #expect(!unrelated.isAnswerable)

        let nowhere = await fixture.retriever().retrieve(QueryAnalyzer.analyze("Офис"), sourceIDs: [])
        #expect(!nowhere.isAnswerable)
    }

    @Test func rerankerReordersAndSeesThePreviousQuestion() async throws {
        let fixture = try Fixture([
            "Офис компании: правила посещения офиса компании.",
            "Компания: офис расположен в Петрозаводске.",
        ])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let reranker = FakeReranker(favourite: "Петрозаводске")

        let result = await fixture.retriever(reranker).retrieve(
            QueryAnalyzer.analyze("А где её офис?", previousQuestion: "Чем занимается компания?"),
            sourceIDs: [fixture.source.id])
        #expect(result.usedReranker)
        #expect(result.candidates.first?.chunk.text.contains("Петрозаводске") == true)
        #expect(result.signals.rerank == 0.95)
        #expect(result.scores.values.contains { $0.rerank == 0.95 })
        #expect(await reranker.queries.first?.contains("Чем занимается компания?") == true)
    }

    @Test func rerankerGetsNoMoreThanItsLimit() async throws {
        let fixture = try Fixture((0..<25).map { "Правило номер \($0) о работе склада." })
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let reranker = FakeReranker(favourite: "номер 3 ")
        _ = await fixture.retriever(reranker).retrieve(
            QueryAnalyzer.analyze("Правила работы склада"), sourceIDs: [fixture.source.id])
        #expect(await reranker.largestBatch == RerankerService.maxCandidates)
    }

    // MARK: - Gate

    private func signals(
        gemma: Double? = nil, coverage: Double = 0, rerank: Double? = nil, stems: Bool = true
    ) -> RelevanceSignals {
        RelevanceSignals(
            gemmaCosine: gemma, systemCosine: 0.95, coverage: coverage, rerank: rerank,
            hasStems: stems, hasCandidates: true)
    }

    @Test func gateFollowsTheEvidence() {
        let gate = RelevanceGate.standard
        #expect(!gate.passes(RelevanceSignals()))
        #expect(gate.passes(signals(gemma: 0.63)))
        #expect(!gate.passes(signals(gemma: 0.60)))
        // The same words are enough even when Gemma disagrees.
        #expect(gate.passes(signals(gemma: 0.55, coverage: 0.5)))
        // A low reranker score never refuses, a high one lets through.
        #expect(gate.passes(signals(gemma: 0.7, rerank: 0.01)))
        #expect(gate.passes(signals(gemma: 0.5, rerank: 0.9)))
        // The system embeddings alone prove nothing.
        #expect(!gate.passes(signals()))
        #expect(gate.passes(signals(coverage: 0.2)))
        #expect(gate.passes(signals(stems: false)))
    }
}
