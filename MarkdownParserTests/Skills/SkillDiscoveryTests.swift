import Foundation
import Testing

@testable import LamoMLX

struct SkillDiscoveryTests {
    @Test func semanticSearchUsesDownloadedEmbeddings() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                probe: probe,
                queryVector: [0.95, 0.05],
                documentVector: { text in
                    text.contains("Краткое резюме") ? [1, 0] : [0, 1]
                }),
            dimension: 2)

        let matches = await discovery.search(query: "сожми материал", limit: 3)
        #expect(matches.first?.skill.id == "summarize")
        #expect(matches.first?.source == .semantic)
        #expect(await probe.loadCount > 0)
        #expect(await probe.documentCalls == 1)

        _ = await discovery.search(query: "сожми материал", limit: 3)
        #expect(await probe.documentCalls == 1)
    }

    @Test func keywordEvidenceBlendsWithSemanticRanking() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                probe: probe,
                queryVector: [0, 1],
                documentVector: { text in
                    text.contains("Ревью кода") ? [0, 1] : [1, 0]
                }),
            dimension: 2)

        let matches = await discovery.search(query: "тесты", limit: 3)
        #expect(matches.first?.skill.id == "code-review")
        #expect(matches.first?.source == .hybrid)
    }

    @Test func weakSemanticMatchesFallBackToKeywords() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                probe: SkillEmbeddingProbe(),
                queryVector: [0, 1],
                documentVector: { _ in [1, 0] }),
            dimension: 2)

        let matches = await discovery.search(query: "план", limit: 3)
        #expect(matches.first?.skill.id == "plan")
        #expect(matches.first?.source == .keyword)

        let unrelated = await discovery.search(
            query: "совершенно другое", limit: 3)
        #expect(unrelated.isEmpty)
    }

    @Test func exactNameOrIDRanksFirst() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                probe: SkillEmbeddingProbe(),
                queryVector: [0.99, 0.01],
                documentVector: { text in
                    text.contains("Краткое резюме") ? [1, 0] : [0, 1]
                }),
            dimension: 2)

        let byName = await discovery.search(query: "План работ", limit: 1)
        #expect(byName.count == 1)
        #expect(byName.first?.skill.id == "plan")
        #expect(byName.first?.source == .exact)

        let byID = await discovery.search(query: "CODE-REVIEW", limit: 1)
        #expect(byID.first?.skill.id == "code-review")
        #expect(byID.first?.source == .exact)
    }

    @Test func missingCheckpointIsNeverLoadedOrDownloaded() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(downloaded: false, probe: probe),
            dimension: 2)

        let matches = await discovery.search(query: "резюме", limit: 3)
        #expect(matches.first?.skill.id == "summarize")
        #expect(await probe.loadCount == 0)
        #expect(await probe.documentCalls == 0)
        #expect(await probe.queryCalls == 0)
    }

    @Test func embeddingFailureFallsBackAndRetriesLater() async {
        let loader = FlakyLoader()
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: SkillEmbeddingClient(
                isDownloaded: { _ in true },
                load: { _ in try await loader.load() },
                embed: { texts, kind, _ in
                    await probe.record(kind)
                    if kind == .query {
                        return texts.map { _ in [1, 0] }
                    }
                    return texts.map { text in
                        text.contains("Краткое резюме") ? [1, 0] : [0, 1]
                    }
                }),
            dimension: 2)

        let first = await discovery.search(query: "сожми материал", limit: 3)
        #expect(first.isEmpty)

        let second = await discovery.search(query: "сожми материал", limit: 3)
        #expect(second.first?.skill.id == "summarize")
        #expect(second.first?.source == .semantic)
        #expect(await loader.attempts >= 2)
    }

    @Test func keywordSearchHandlesInflectionAndCase() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                downloaded: false, probe: SkillEmbeddingProbe()),
            dimension: 2)

        let cases: [(query: String, id: String)] = [
            ("СОКРАТИ", "summarize"),
            ("конспект", "summarize"),
            ("перепиши", "rewrite"),
            ("планы", "plan"),
            ("баги", "code-review"),
            ("кода", "code-review"),
        ]
        for (query, id) in cases {
            let matches = await discovery.search(query: query, limit: 3)
            #expect(matches.first?.skill.id == id, "query: \(query)")
        }
    }

    @Test func shortAndStopWordQueriesReturnNothing() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                downloaded: false, probe: SkillEmbeddingProbe()),
            dimension: 2)

        #expect(await discovery.search(query: " ", limit: 3).isEmpty)
        #expect(await discovery.search(query: "и в на", limit: 3).isEmpty)
        #expect(await discovery.search(query: "please the", limit: 3).isEmpty)
        #expect(await discovery.search(query: "совершенно другое", limit: 3).isEmpty)
    }

    @Test func resultsAreCappedAndAtLeastOne() async {
        let catalog = (1...7).map { index in
            SkillDefinition(
                metadata: SkillMetadata(
                    id: "skill-\(index)",
                    name: "Навык \(index)",
                    summary: "Общая задача",
                    tags: ["общее"]),
                instructions: "")
        }
        let discovery = SkillDiscovery(
            catalog: catalog,
            embedding: Self.client(
                downloaded: false, probe: SkillEmbeddingProbe()),
            dimension: 2)

        let capped = await discovery.search(query: "общее", limit: 99)
        #expect(capped.count == 5)
        #expect(capped.allSatisfy { $0.source == .keyword })

        let minimum = await discovery.search(query: "общее", limit: 0)
        #expect(minimum.count == 1)
    }

    @Test func definitionLookupIsCaseInsensitive() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                downloaded: false, probe: SkillEmbeddingProbe()),
            dimension: 2)

        let byID = await discovery.definition(id: "SUMMARIZE")
        #expect(byID?.instructions == "SUMMARY-INSTRUCTIONS")
        #expect(await discovery.definition(id: "Краткое резюме")?.id == "summarize")
        #expect(await discovery.definition(id: " plan ")?.id == "plan")
        #expect(await discovery.definition(id: "") == nil)
        #expect(await discovery.definition(id: "unknown") == nil)
    }

    @Test func concurrentSearchesShareDocumentEmbeddings() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                probe: probe,
                queryVector: [1, 0],
                documentVector: { _ in [1, 0] }),
            dimension: 2)

        async let first = discovery.search(query: "сожми текст", limit: 3)
        async let second = discovery.search(query: "сожми текст", limit: 3)
        _ = await (first, second)

        #expect(await probe.documentCalls == 1)
    }

    @Test func metadataIsExposedInCatalogOrder() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(
                downloaded: false, probe: SkillEmbeddingProbe()),
            dimension: 2)

        let ids = (await discovery.allMetadata).map(\.id)
        #expect(ids == ["summarize", "code-review", "plan", "rewrite"])
    }

    // MARK: - Fixtures

    private static let catalog = [
        SkillDefinition(
            metadata: SkillMetadata(
                id: "summarize",
                name: "Краткое резюме",
                summary: "Сжимает длинный текст и выделяет главное",
                tags: ["резюме", "текст", "сокращение", "конспект"]),
            instructions: "SUMMARY-INSTRUCTIONS"),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "code-review",
                name: "Ревью кода",
                summary: "Проверяет ошибки и тесты",
                tags: ["код", "review", "тесты", "баги"]),
            instructions: "CODE-INSTRUCTIONS"),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "plan",
                name: "План работ",
                summary: "Разбивает задачу на шаги",
                tags: ["план", "шаги", "проект", "планирование"]),
            instructions: "PLAN-INSTRUCTIONS"),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "rewrite",
                name: "Редактура",
                summary: "Улучшает стиль и ясность",
                tags: ["редактура", "стиль", "переписать", "ясность"]),
            instructions: "REWRITE-INSTRUCTIONS"),
    ]

    private static func client(
        downloaded: Bool = true,
        probe: SkillEmbeddingProbe,
        queryVector: [Float] = [1, 0],
        documentVector: @escaping @Sendable (String) -> [Float] = { _ in [1, 0] }
    ) -> SkillEmbeddingClient {
        SkillEmbeddingClient(
            isDownloaded: { _ in downloaded },
            load: { _ in await probe.recordLoad() },
            embed: { texts, kind, _ in
                await probe.record(kind)
                if kind == .query {
                    return texts.map { _ in queryVector }
                }
                return texts.map(documentVector)
            })
    }
}

private enum SkillTestError: Error {
    case loadFailed
}

private actor SkillEmbeddingProbe {
    private(set) var loadCount = 0
    private(set) var documentCalls = 0
    private(set) var queryCalls = 0

    func recordLoad() {
        loadCount += 1
    }

    func record(_ kind: MemoryEmbeddingKind) {
        switch kind {
        case .document:
            documentCalls += 1
        case .query:
            queryCalls += 1
        }
    }
}

private actor FlakyLoader {
    private(set) var attempts = 0

    func load() throws {
        attempts += 1
        if attempts == 1 {
            throw SkillTestError.loadFailed
        }
    }
}
