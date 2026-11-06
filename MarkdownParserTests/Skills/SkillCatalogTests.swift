import Foundation
import Testing

@testable import LamoMLX

struct SkillCatalogTests {
    @Test func catalogIsWellFormed() {
        let catalog = SkillCatalog.builtIn
        #expect(catalog.count >= 20)
        #expect(Set(catalog.map(\.id)).count == catalog.count)
        #expect(Set(catalog.map(\.metadata.name)).count == catalog.count)

        for skill in catalog {
            let metadata = skill.metadata
            #expect(!metadata.id.isEmpty, "empty id")
            #expect(metadata.id == metadata.id.lowercased(), "id: \(metadata.id)")
            #expect(
                metadata.id.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" },
                "id: \(metadata.id)")
            #expect(!metadata.id.hasPrefix("-"), "id: \(metadata.id)")
            #expect(!metadata.id.hasSuffix("-"), "id: \(metadata.id)")
            #expect(!metadata.name.isEmpty, "id: \(metadata.id)")
            #expect(!metadata.summary.isEmpty, "id: \(metadata.id)")
            #expect(metadata.tags.count >= 4, "id: \(metadata.id)")
            #expect(!skill.instructions.isEmpty, "id: \(metadata.id)")
            #expect(metadata.searchText.contains(metadata.id), "id: \(metadata.id)")
            #expect(
                metadata.tags.contains { Self.hasCyrillic($0) },
                "no Cyrillic tag: \(metadata.id)")
            #expect(
                metadata.tags.contains { Self.hasLatin($0) },
                "no Latin tag: \(metadata.id)")
        }
    }

    @Test func everySkillIsReachableByIDAndName() async {
        let discovery = SkillDiscovery(
            catalog: SkillCatalog.builtIn,
            embedding: Self.keywordOnly,
            dimension: 2)

        for skill in SkillCatalog.builtIn {
            let byID = await discovery.search(query: skill.metadata.id, limit: 1)
            #expect(byID.first?.skill.id == skill.id, "id: \(skill.metadata.id)")
            #expect(byID.first?.source == .exact, "id: \(skill.metadata.id)")

            let byName = await discovery.search(
                query: skill.metadata.name, limit: 1)
            #expect(byName.first?.skill.id == skill.id, "name: \(skill.metadata.name)")
            #expect(byName.first?.source == .exact, "name: \(skill.metadata.name)")

            #expect(
                await discovery.definition(id: skill.metadata.id) == skill,
                "definition: \(skill.metadata.id)")
        }
    }

    @Test func representativeRequestsFindTheIntendedSkill() async {
        let discovery = SkillDiscovery(
            catalog: SkillCatalog.builtIn,
            embedding: Self.keywordOnly,
            dimension: 2)

        let cases: [(query: String, id: String)] = [
            ("переведи на английский", "translate"),
            ("объясни простыми словами", "explain"),
            ("накидай идей", "brainstorm"),
            ("сравни варианты", "compare"),
            ("составь план текста", "outline"),
            ("вычитай текст", "proofread"),
            ("напиши письмо", "email"),
            ("протокол встречи", "meeting-notes"),
            ("извлеки поля в json", "extract"),
            ("почему падает приложение", "debug"),
            ("напиши тесты", "write-tests"),
            ("отрефактори функцию", "refactor"),
            ("проанализируй таблицу", "data-analysis"),
            ("напиши readme", "technical-writing"),
            ("план обучения", "study-plan"),
            ("напиши требования к фиче", "product-spec"),
        ]

        for (query, id) in cases {
            let matches = await discovery.search(query: query, limit: 3)
            #expect(matches.first?.skill.id == id, "query: \(query)")
        }
    }

    // MARK: - Fixtures

    private static let keywordOnly = SkillEmbeddingClient(
        isDownloaded: { _ in false },
        load: { _ in },
        embed: { _, _, _ in [] })

    private static func hasCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    private static func hasLatin(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0041...0x007A).contains($0.value) }
    }
}
