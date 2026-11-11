import Foundation

@testable import LamoMLX

/// Measures the current keyword-only retrieval path on the synthetic corpus.
/// The NL fallback is disabled so the numbers do not depend on whether the
/// developer machine has system embedding assets installed.
@MainActor
enum RetrievalBaselineEval {
    static func run() async throws -> EvalReport {
        let corpus = try EvalFixtures.decodeJSONL(
            RetrievalCorpusEntry.self, EvalFixtures.corpusJSONL)
        let queries = try EvalFixtures.decodeJSONL(
            RetrievalQuery.self, EvalFixtures.retrievalJSONL)

        let store = try MemoryStore.inMemory()
        var corpusIDByUUID: [UUID: String] = [:]
        for entry in corpus {
            let id = UUID()
            corpusIDByUUID[id] = entry.id
            if entry.isFact {
                try await store.insert(
                    MemoryItem(id: id, kind: .semantic, text: entry.text),
                    sources: [])
            } else {
                try await store.insertChunk(
                    ConversationChunk(
                        id: id,
                        conversationID: UUID(),
                        messageIDs: ["index-0"],
                        text: entry.text))
            }
        }

        let retriever = MemoryRetriever(
            store: store,
            router: MemoryEmbeddingRouter(
                embedding: MemoryEmbeddingService.shared,
                naturalLanguage: NaturalLanguageEmbedder.shared,
                cache: MemoryEmbeddingCache(),
                allowNaturalLanguage: false))

        var answeredQueries = 0
        var recallHits = 0
        var reciprocalRankSum = 0.0
        var noAnswerQueries = 0
        var noAnswerEmpty = 0
        var failures: [String] = []

        for query in queries {
            let response = await retriever.search(
                query: query.query,
                limit: 5,
                primaryReady: false,
                primaryModelID: MemoryEmbeddingModel.repositoryID)
            let selected = response.results.compactMap { corpusIDByUUID[$0.id] }

            if query.gold.isEmpty {
                noAnswerQueries += 1
                if response.results.isEmpty {
                    noAnswerEmpty += 1
                } else {
                    failures.append(
                        "false_positive \(query.id): \(selected.joined(separator: ","))")
                }
                continue
            }

            answeredQueries += 1
            let gold = Set(query.gold)
            if let position = selected.firstIndex(where: { gold.contains($0) }) {
                recallHits += 1
                reciprocalRankSum += 1 / Double(position + 1)
            } else {
                failures.append(
                    "miss \(query.id): gold \(query.gold.joined(separator: ",")), "
                        + "got \(selected.joined(separator: ","))")
            }
        }

        let recall =
            answeredQueries == 0 ? 0 : Double(recallHits) / Double(answeredQueries)
        let mrr =
            answeredQueries == 0 ? 0 : reciprocalRankSum / Double(answeredQueries)
        let emptyRate =
            noAnswerQueries == 0 ? 0 : Double(noAnswerEmpty) / Double(noAnswerQueries)

        return EvalSupport.makeReport(
            suite: "retrieval-baseline",
            metrics: [
                "queries": Double(queries.count),
                "answered_queries": Double(answeredQueries),
                "recall@5": recall,
                "mrr": mrr,
                "no_answer_queries": Double(noAnswerQueries),
                "empty_rate_on_no_answer": emptyRate,
                "false_positive_rate_on_no_answer": 1 - emptyRate,
                "corpus.facts": Double(corpus.filter(\.isFact).count),
                "corpus.chunks": Double(corpus.filter { !$0.isFact }.count),
            ],
            failures: failures)
    }
}
