import Foundation
import Testing

@testable import LamoMLX

/// Measures the current keyword-only retrieval path on the synthetic corpus.
/// The NL fallback is disabled so the numbers do not depend on whether the
/// developer machine has system embedding assets installed.
@MainActor
enum RetrievalBaselineEval {
    static func run(
        useFTS2: Bool,
        useRankingV2: Bool,
        rankingConfig: MemoryRankingConfig = MemoryRankingConfig(),
        suite: String
    ) async throws -> EvalReport {
        let corpus = try EvalFixtures.decodeJSONL(
            RetrievalCorpusEntry.self, EvalFixtures.corpusJSONL)
        let queries = try EvalFixtures.decodeJSONL(
            RetrievalQuery.self, EvalFixtures.retrievalJSONL)

        let store = try MemoryStore.inMemory()
        let referenceDate = Date(timeIntervalSince1970: 1_795_000_000)
        var corpusIDByUUID: [UUID: String] = [:]
        for (index, entry) in corpus.enumerated() {
            let id = try #require(UUID(uuidString: String(
                format: "00000000-0000-0000-0000-%012d", index + 1)))
            let date = referenceDate.addingTimeInterval(Double(index))
            corpusIDByUUID[id] = entry.id
            if entry.isFact {
                try await store.insert(
                    MemoryItem(id: id, kind: .semantic, text: entry.text, createdAt: date, updatedAt: date),
                    sources: [])
            } else {
                let parts = ConversationChunkBuilder.parts(of: entry.text)
                try await store.insertChunk(
                    ConversationChunk(
                        id: id,
                        conversationID: id,
                        messageIDs: ["index-0"],
                        text: entry.text,
                        userText: parts.user,
                        assistantText: String(
                            parts.assistant.prefix(
                                ConversationChunkBuilder.maxAssistantCharacters)),
                        createdAt: date))
            }
        }

        let retriever = MemoryRetriever(
            store: store,
            router: MemoryEmbeddingRouter(
                embedding: MemoryEmbeddingService.shared,
                naturalLanguage: NaturalLanguageEmbedder.shared,
                cache: MemoryEmbeddingCache(),
                allowNaturalLanguage: false))

        // r020 stays in overall recall. Its adjective-to-noun pair is
        // derivation, so it does not exercise inflection.
        let morphologyIDs: Set<String> = ["r007", "r016", "r017", "r018", "r019", "r021"]
        var answeredQueries = 0
        var recallHits = 0
        var reciprocalRankSum = 0.0
        var morphologyQueries = 0
        var morphologyHits = 0
        var returnedResults = 0
        var returnedRelevant = 0
        var noAnswerQueries = 0
        var noAnswerEmpty = 0
        var failures: [String] = []

        for query in queries {
            let response = await retriever.search(
                query: query.query,
                limit: 5,
                now: referenceDate.addingTimeInterval(Double(corpus.count)),
                primaryReady: false,
                primaryModelID: MemoryEmbeddingModel.repositoryID,
                useFTS2: useFTS2,
                useRankingV2: useRankingV2,
                rankingConfig: rankingConfig)
            let selected = response.results.compactMap { corpusIDByUUID[$0.id] }
            returnedResults += selected.count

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
            returnedRelevant += selected.filter { gold.contains($0) }.count
            if let position = selected.firstIndex(where: { gold.contains($0) }) {
                recallHits += 1
                reciprocalRankSum += 1 / Double(position + 1)
                if morphologyIDs.contains(query.id) { morphologyHits += 1 }
            } else {
                failures.append(
                    "miss \(query.id): gold \(query.gold.joined(separator: ",")), "
                        + "got \(selected.joined(separator: ","))")
            }
            if morphologyIDs.contains(query.id) { morphologyQueries += 1 }
        }

        let recall =
            answeredQueries == 0 ? 0 : Double(recallHits) / Double(answeredQueries)
        let mrr =
            answeredQueries == 0 ? 0 : reciprocalRankSum / Double(answeredQueries)
        let emptyRate =
            noAnswerQueries == 0 ? 0 : Double(noAnswerEmpty) / Double(noAnswerQueries)

        return EvalSupport.makeReport(
            suite: suite,
            metrics: [
                "queries": Double(queries.count),
                "answered_queries": Double(answeredQueries),
                "recall@5": recall,
                "mrr": mrr,
                "no_answer_queries": Double(noAnswerQueries),
                "empty_rate_on_no_answer": emptyRate,
                "false_positive_rate_on_no_answer": 1 - emptyRate,
                "precision@5": returnedResults == 0
                    ? 0 : Double(returnedRelevant) / Double(returnedResults),
                "morphology_queries": Double(morphologyQueries),
                "morphology_recall": morphologyQueries == 0
                    ? 0 : Double(morphologyHits) / Double(morphologyQueries),
                "corpus.facts": Double(corpus.filter(\.isFact).count),
                "corpus.chunks": Double(corpus.filter { !$0.isFact }.count),
            ],
            failures: failures)
    }
}
