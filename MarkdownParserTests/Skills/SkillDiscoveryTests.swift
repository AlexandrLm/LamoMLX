import Foundation
import Testing

@testable import LamoMLX

struct SkillDiscoveryTests {
    @Test func semanticSearchUsesDownloadedEmbeddings() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.semanticClient(probe: probe),
            dimension: 2)

        let matches = await discovery.search(query: "сократи отчёт", limit: 3)
        #expect(matches.first?.skill.id == "summarize")
        #expect(await probe.loadCount > 0)
        #expect(await probe.documentCalls == 1)

        _ = await discovery.search(query: "сократи отчёт", limit: 3)
        #expect(await probe.documentCalls == 1)
    }

    @Test func keywordFallbackWorksWithoutEmbeddings() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(downloaded: false, probe: probe),
            dimension: 2)

        let matches = await discovery.search(query: "резюме", limit: 3)
        #expect(matches.first?.skill.id == "summarize")
        #expect(await probe.loadCount == 0)
        #expect(
            await discovery.definition(id: "SUMMARIZE")?.instructions
                == "SUMMARY-INSTRUCTIONS")
    }

    @Test func missingCheckpointIsNeverLoadedOrDownloaded() async {
        let probe = SkillEmbeddingProbe()
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(downloaded: false, probe: probe),
            dimension: 2)

        let matches = await discovery.search(query: "код", limit: 3)
        #expect(matches.first?.skill.id == "code-review")
        #expect(await probe.loadCount == 0)
    }

    @Test func embeddingFailureFallsBackToKeywords() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: SkillEmbeddingClient(
                isDownloaded: { _ in true },
                load: { _ in throw SkillTestError.loadFailed },
                embed: { _, _, _ in [] }),
            dimension: 2)

        let matches = await discovery.search(query: "ревью кода", limit: 3)
        #expect(matches.first?.skill.id == "code-review")
    }

    @Test func shortAndUnknownQueriesReturnNothing() async {
        let discovery = SkillDiscovery(
            catalog: Self.catalog,
            embedding: Self.client(downloaded: false, probe: SkillEmbeddingProbe()),
            dimension: 2)

        #expect(await discovery.search(query: " ", limit: 3).isEmpty)
        #expect(await discovery.search(query: "совершенно другое", limit: 3).isEmpty)
    }

    // MARK: - Fixtures

    private static let catalog = [
        SkillDefinition(
            metadata: SkillMetadata(
                id: "summarize",
                name: "Краткое резюме",
                summary: "Сжимает длинный текст",
                tags: ["резюме", "текст"]),
            instructions: "SUMMARY-INSTRUCTIONS"),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "code-review",
                name: "Ревью кода",
                summary: "Проверяет ошибки и тесты",
                tags: ["код", "review"]),
            instructions: "CODE-INSTRUCTIONS"),
    ]

    private static func client(
        downloaded: Bool,
        probe: SkillEmbeddingProbe
    ) -> SkillEmbeddingClient {
        SkillEmbeddingClient(
            isDownloaded: { _ in downloaded },
            load: { _ in await probe.recordLoad() },
            embed: { texts, kind, _ in
                await probe.record(kind)
                if kind == .query { return [[1, 0]] }
                return texts.map { _ in [1, 0] }
            })
    }

    private static func semanticClient(
        probe: SkillEmbeddingProbe
    ) -> SkillEmbeddingClient {
        SkillEmbeddingClient(
            isDownloaded: { _ in true },
            load: { _ in await probe.recordLoad() },
            embed: { texts, kind, _ in
                await probe.record(kind)
                if kind == .query { return [[0.95, 0.05]] }
                return texts.map { text in
                    text.contains("Краткое резюме") ? [1, 0] : [0, 1]
                }
            })
    }
}

private enum SkillTestError: Error {
    case loadFailed
}

private actor SkillEmbeddingProbe {
    private(set) var loadCount = 0
    private(set) var documentCalls = 0

    func recordLoad() {
        loadCount += 1
    }

    func record(_ kind: MemoryEmbeddingKind) {
        if kind == .document { documentCalls += 1 }
    }
}
