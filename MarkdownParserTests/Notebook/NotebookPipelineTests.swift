import Foundation
import Testing

@testable import LamoMLX

struct NotebookPipelineTests {
    // MARK: - Parsing

    @Test func markdownBlocksKeepStructure() {
        let text = """
            # Отчёт

            Вступление первой строки
            продолжается здесь.

            ## Методика

            - пункт один
            - пункт два

            | Год | Выручка |
            | --- | --- |
            | 2024 | 12 |

            ```swift
            let x = 1
            ```
            """
        let blocks = TextStructureParser.parse(text, isMarkdown: true)
        #expect(blocks.map(\.kind) == [
            .heading, .paragraph, .heading, .listItem, .listItem, .table, .code,
        ])
        #expect(blocks[0].level == 1)
        #expect(blocks[1].text == "Вступление первой строки продолжается здесь.")
        #expect(blocks[2].level == 2)
        #expect(blocks[5].text.contains("| 2024 | 12 |"))
    }

    @Test func plainTextFindsNumberedHeadings() {
        let text = """
            1.2 Методика исследования

            Мы опросили сто человек в трёх городах и сравнили ответы между группами по возрасту и доходу, чтобы понять различия.
            """
        let blocks = TextStructureParser.parse(text, isMarkdown: false)
        #expect(blocks.first?.kind == .heading)
        #expect(blocks.first?.level == 2)
    }

    @Test func hyphenatedLinesAreJoined() {
        #expect(TextStructureParser.joinLines(["инфор-", "мация есть"]) == "информация есть")
        #expect(TextStructureParser.joinLines(["Санкт-", "Петербург"]) == "Санкт- Петербург")
    }

    // MARK: - Cleaning

    @Test func runningHeadsAndPageNumbersAreRemoved() {
        var blocks: [SourceBlock] = []
        for page in 0..<6 {
            blocks.append(
                SourceBlock(
                    kind: .paragraph, text: "Годовой отчёт 2024", page: page,
                    box: BlockBox(x: 0.1, y: 0.02, width: 0.5, height: 0.02)))
            blocks.append(
                SourceBlock(
                    kind: .paragraph, text: "Содержимое страницы \(page) с текстом.", page: page,
                    box: BlockBox(x: 0.1, y: 0.3, width: 0.8, height: 0.2)))
            blocks.append(
                SourceBlock(
                    kind: .paragraph, text: "\(page + 1)", page: page,
                    box: BlockBox(x: 0.5, y: 0.95, width: 0.02, height: 0.02)))
        }
        let pages = (0..<6).map {
            SourcePage(
                index: $0, width: 600, height: 800, origin: .textLayer, quality: 1,
                hasVisualContent: false)
        }
        let cleaned = TextCleaner.clean(
            ExtractedDocument(title: "t", pages: pages, blocks: blocks))
        #expect(cleaned.blocks.count == 6)
        #expect(cleaned.blocks.allSatisfy { $0.text.hasPrefix("Содержимое") })
    }

    @Test func pageNumberPatterns() {
        #expect(TextCleaner.isPageNumber("12"))
        #expect(TextCleaner.isPageNumber("- 12 -"))
        #expect(TextCleaner.isPageNumber("стр. 4"))
        #expect(TextCleaner.isPageNumber("Page 3 of 10"))
        #expect(!TextCleaner.isPageNumber("2024 год"))
    }

    @Test func textLayerQualityRejectsGarbage() {
        let good = "Это обычный текст страницы, в котором много слов и нормальные пробелы между ними."
        #expect(TextLayerQuality.score(good) > TextLayerQuality.acceptable)
        #expect(TextLayerQuality.score("(cid:12)(cid:13)(cid:14) (cid:15)(cid:16)(cid:17)") < 0.5)
        let mojibake = "Ïðèâåò ìèð ýòî òåêñò â íåïðàâèëüíîé êîäèðîâêå äëÿ ïðîâåðêè"
        #expect(TextLayerQuality.score(mojibake) < TextLayerQuality.acceptable)
        #expect(TextLayerQuality.score("12") == 0)
    }

    // MARK: - Structure and chunks

    @Test func sectionsFollowHeadingsAndPaths() {
        let blocks = [
            SourceBlock(kind: .paragraph, text: "Преамбула."),
            SourceBlock(kind: .heading, level: 1, text: "Глава 1"),
            SourceBlock(kind: .paragraph, text: "Текст главы."),
            SourceBlock(kind: .heading, level: 2, text: "Раздел 1.1"),
            SourceBlock(kind: .paragraph, text: "Текст раздела."),
            SourceBlock(kind: .heading, level: 1, text: "Глава 2"),
            SourceBlock(kind: .paragraph, text: "Текст второй главы."),
        ]
        let result = StructureBuilder.build(ExtractedDocument(title: "Книга", blocks: blocks))
        #expect(result.sections.count == 4)
        let sub = result.sections[2]
        #expect(sub.title == "Раздел 1.1")
        #expect(StructureBuilder.headingPath(for: sub, in: result.sections) == "Глава 1 › Раздел 1.1")
        #expect(result.sections[3].parentOrdinal == nil)
    }

    @Test func outlineBecomesHeadings() {
        let blocks = [
            SourceBlock(kind: .paragraph, text: "Введение в тему", page: 0),
            SourceBlock(kind: .paragraph, text: "Текст введения.", page: 0),
            SourceBlock(kind: .paragraph, text: "Текст первой главы.", page: 1),
        ]
        let outline = [
            OutlineEntry(title: "Введение в тему", level: 1, page: 0),
            OutlineEntry(title: "Первая глава", level: 1, page: 1),
        ]
        let result = StructureBuilder.build(
            ExtractedDocument(title: "Книга", blocks: blocks, outline: outline))
        #expect(result.sections.map(\.title) == ["Введение в тему", "Первая глава"])
        #expect(result.blocks[0].kind == .heading)
    }

    @Test func chunksStayInsideSectionsAndTablesAreSeparate() {
        let long = String(repeating: "Предложение о методике исследования и его результатах. ", count: 60)
        let blocks = [
            SourceBlock(kind: .heading, level: 1, text: "Методика"),
            SourceBlock(kind: .paragraph, text: long),
            SourceBlock(kind: .table, text: "| a | b |\n| --- | --- |\n| 1 | 2 |"),
            SourceBlock(kind: .heading, level: 1, text: "Итоги"),
            SourceBlock(kind: .paragraph, text: "Короткий итог."),
        ]
        let structure = StructureBuilder.build(ExtractedDocument(title: "Док", blocks: blocks))
        let chunks = Chunker.chunk(blocks: structure.blocks, sections: structure.sections)
        #expect(chunks.count >= 4)
        #expect(chunks.allSatisfy { $0.tokens <= Chunker.maxTokens + Chunker.minTokens })
        #expect(chunks.contains { $0.kind == .table })
        #expect(chunks.last?.headingPath == "Итоги")
        #expect(Set(chunks.map(\.sectionOrdinal)).count == 2)
        // Overlap: consecutive parts of a long paragraph share a sentence.
        let parts = chunks.filter { $0.kind == .text && $0.headingPath == "Методика" }
        #expect(parts.count >= 2)
    }

    @Test func longTablesRepeatTheirHeader() {
        var rows = ["| Год | Выручка |", "| --- | --- |"]
        for year in 1900..<2000 { rows.append("| \(year) | значение \(year) |") }
        let parts = Chunker.splitTable(rows.joined(separator: "\n"))
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.hasPrefix("| Год | Выручка |\n| --- | --- |") })
    }

    // MARK: - Query

    @Test func queryIntents() {
        #expect(QueryAnalyzer.analyze("О чём этот документ?").intent == .overview)
        #expect(QueryAnalyzer.analyze("Сравни подходы А и Б").intent == .compare)
        #expect(QueryAnalyzer.analyze("Что на странице 12?").intent == .navigation(page: 11, section: nil))
        #expect(QueryAnalyzer.analyze("Что сказано в главе 3").intent == .navigation(page: nil, section: "3"))
        #expect(QueryAnalyzer.analyze("Какая выручка в 2024 году?").intent == .lookup)
        #expect(QueryAnalyzer.analyze("Кто главный герой романа?").intent == .lookup)
    }

    @Test func followUpIncludesPreviousQuestion() {
        let query = QueryAnalyzer.analyze(
            "А почему?", previousQuestion: "Как изменилась выручка в 2024 году")
        #expect(query.isFollowUp)
        #expect(query.searchText.contains("выручка"))
        #expect(query.ftsExpression.contains("\"выручка\"*"))
    }

    // MARK: - Citations

    private func passage(_ number: Int, _ text: String, source: UUID = UUID()) -> NotebookPassage {
        let chunk = SourceChunk(
            ordinal: number, sectionOrdinal: 0, kind: .text, text: text, headingPath: "Раздел",
            pageFrom: number, pageTo: number, blockFrom: 0, blockTo: 1,
            tokens: NotebookTokens.estimate(text), boxes: [])
        return NotebookPassage(
            number: number,
            chunks: [
                RetrievedChunk(
                    id: Int64(number), sourceID: source, sourceTitle: "Отчёт", sourceKind: .pdf,
                    chunk: chunk, score: 1, coverage: 1)
            ],
            score: 1)
    }

    @Test func markerParsingHandlesVariants() {
        #expect(CitationParser.numbers(in: "текст [1][3] и [2, 4] и [5-7] и 【8】 и [^9]")
            == [1, 3, 2, 4, 5, 6, 7, 8, 9])
        #expect(CitationParser.strippingMarkers("Выручка выросла [1].") == "Выручка выросла.")
    }

    @Test func verifierKeepsReattachesAndDropsCitations() {
        let passages = [
            passage(1, "Выручка компании выросла на 12 процентов в 2024 году благодаря экспорту."),
            passage(2, "Операционные расходы увеличились на 4 процента за отчётный период."),
        ]
        let answer = """
            Выручка компании выросла на 12 процентов в 2024 году [2]. \
            Операционные расходы увеличились на 4 процента. \
            Компания открыла офис на Луне и наняла марсиан [1].
            """
        let verified = CitationVerifier.verify(answer: answer, passages: passages)
        // Wrong [2] → re-attached to passage 1, which becomes [1].
        #expect(verified.text.contains("в 2024 году [1]."))
        // Missing citation added for the costs sentence.
        #expect(verified.text.contains("на 4 процента [2]."))
        // Unsupported claim loses its marker.
        #expect(verified.text.hasSuffix("наняла марсиан."))
        #expect(verified.citations.map(\.number) == [1, 2])
        #expect(verified.claimCount == 3)
        #expect(abs(verified.supportRatio - 2.0 / 3.0) < 0.01)
        #expect(!verified.needsFallback)
    }

    @Test func verifierFlagsUnsupportedAnswers() {
        let passages = [passage(1, "Документ описывает правила хранения образцов в лаборатории.")]
        let verified = CitationVerifier.verify(
            answer: "Президент подписал указ о налогах. Новые ставки вступят в силу весной.",
            passages: passages)
        #expect(verified.needsFallback)
        #expect(verified.citations.isEmpty)
    }

    @Test func verifierDetectsNotFound() {
        let verified = CitationVerifier.verify(
            answer: "В источниках нет информации об этом.",
            passages: [passage(1, "Текст о другом предмете обсуждения.")])
        #expect(verified.saysNotFound)
        #expect(verified.needsFallback)
    }

    @Test(arguments: [
        "The provided documents do not state the colour of the bridge.",
        "Информация в документах не содержит указания на цвет корпуса.",
        "В договоре об этом не сказано.",
        "Based on the documents, there is no mention of a client library.",
    ])
    func verifierRecognizesOtherRefusals(answer: String) {
        #expect(CitationVerifier.saysNotFound(answer))
    }

    @Test func anAnswerIsNotARefusal() {
        #expect(!CitationVerifier.saysNotFound("Залог составляет полторы суммы аренды [1]."))
    }

    @Test func markersArePlacedBeforeFinalPunctuation() {
        #expect(CitationVerifier.place(markers: [1, 2], in: "Факт.") == "Факт [1][2].")
        #expect(CitationVerifier.place(markers: [3], in: "- пункт") == "- пункт [3]")
    }

    // MARK: - Context

    @Test func assemblerMergesNeighboursAndRespectsBudget() {
        let source = UUID()
        func chunk(_ ordinal: Int, score: Double, tokens: Int = 300) -> RetrievedChunk {
            RetrievedChunk(
                id: Int64(ordinal), sourceID: source, sourceTitle: "Док", sourceKind: .pdf,
                chunk: SourceChunk(
                    ordinal: ordinal, sectionOrdinal: 0, kind: .text, text: "текст \(ordinal)",
                    headingPath: "", pageFrom: nil, pageTo: nil, blockFrom: 0, blockTo: 1,
                    tokens: tokens, boxes: []),
                score: score, coverage: 0.5)
        }
        let passages = ContextAssembler.assemble(
            candidates: [chunk(4, score: 0.9), chunk(5, score: 0.8), chunk(9, score: 0.5),
                chunk(1, score: 0.1)],
            maxPassages: 6, tokenBudget: 1_000, order: .documentOrder, database: nil)
        // 4 and 5 merge; 1 is below 35% of the best; budget allows three chunks.
        #expect(passages.count == 2)
        #expect(passages[0].chunks.map(\.chunk.ordinal) == [4, 5])
        #expect(passages.map(\.number) == [1, 2])

        let bestLast = ContextAssembler.assemble(
            candidates: [chunk(4, score: 0.9), chunk(9, score: 0.5)],
            maxPassages: 6, tokenBudget: 1_000, order: .bestLast, database: nil)
        #expect(bestLast.last?.chunks.first?.chunk.ordinal == 4)
    }

    // MARK: - Profiles and budget

    @Test func everyCatalogFamilyHasAProfile() {
        for variant in ModelCatalog.variants {
            let profile = NotebookModelProfile.profile(for: variant)
            #expect(profile.maxPassages >= 3)
            let budget = NotebookBudget.make(
                variant: variant, profile: profile, thinking: false,
                prefillTokensPerSecond: nil, physicalMemory: 16 * 1_073_741_824,
                availableBytes: nil)
            #expect(budget.contextTokens >= 4_096)
            #expect(budget.turnPromptTokens >= 1_200)
        }
        let small = NotebookModelProfile.profile(for: ModelVariant.miniCPM5OneB4Bit)
        #expect(small.tier == .small)
        #expect(small.passageOrder == .bestLast)
        let large = NotebookModelProfile.profile(for: ModelVariant.qwen35FourB4Bit)
        #expect(large.tier == .large)
        #expect(large.pageImages == 2)
    }

    @Test func nanbeigeGetsASmallerWindowThanQwenOnAPhone() {
        let phone = 8 * 1_073_741_824
        let nanbeige = ModelVariant.nanbeigeThreeB4Bit
        let qwen = ModelVariant.qwen35TwoB4Bit
        let nb = NotebookBudget.make(
            variant: nanbeige, profile: .profile(for: nanbeige), thinking: false,
            prefillTokensPerSecond: nil, physicalMemory: phone, availableBytes: nil)
        let qw = NotebookBudget.make(
            variant: qwen, profile: .profile(for: qwen), thinking: false,
            prefillTokensPerSecond: nil, physicalMemory: phone, availableBytes: nil)
        #expect(nb.contextTokens < qw.contextTokens)
    }

    @Test func historyDropsMarkersAndKeepsPairs() {
        let notebook = UUID()
        let messages = [
            NotebookMessage(notebookID: notebook, role: .user, text: "Вопрос"),
            NotebookMessage(notebookID: notebook, role: .assistant, text: "Ответ [1]."),
        ]
        let turns = NotebookPromptBuilder.history(messages, turns: 3)
        #expect(turns.count == 2)
        #expect(turns[1].text == "Ответ.")
    }
}
