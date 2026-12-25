import CoreGraphics
import Foundation
import PDFKit
import Testing

@testable import LamoMLX

struct NotebookServicesTests {
    // MARK: - Storage

    @Test func updatingASourceKeepsItsIndex() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("notebook-upsert-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try NotebookDatabase(directory: directory)
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        var source = NotebookSource(
            notebookID: notebook.id, kind: .markdown, title: "Отчёт", sha256: "x")
        try database.insert(source)
        let chunk = SourceChunk(
            ordinal: 0, sectionOrdinal: 0, kind: .text, text: "Выручка выросла.",
            headingPath: "", pageFrom: nil, pageTo: nil, blockFrom: 0, blockTo: 1, tokens: 5,
            boxes: [])
        try database.replaceDocument(
            sourceID: source.id, sourceTitle: "Отчёт", pages: [], blocks: [], sections: [],
            chunks: [chunk])

        // The ingestor saves the source right after indexing; a REPLACE
        // would cascade-delete the chunks it just wrote.
        source.status = .ready
        source.ocrMode = .model
        try database.updatePipelineState(source)

        #expect(try database.fetchChunks(sourceID: source.id).count == 1)
        #expect(try database.fetchSource(source.id)?.ocrMode == .model)
        #expect(try database.fetchSource(source.id)?.status == .ready)
    }

    /// The pipeline works on a snapshot for a minute or more. What the user
    /// or the guide changed meanwhile must survive its next write.
    @Test func thePipelineDoesNotUndoOtherChanges() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try NotebookDatabase(directory: directory)
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        var snapshot = NotebookSource(
            notebookID: notebook.id, kind: .pdf, title: "scan_0023", sha256: "x")
        try database.insert(snapshot)

        try database.setSelected(snapshot.id, false)
        try database.renameSource(snapshot.id, to: "Договор")
        try database.updateSourceGuide(
            sourceID: snapshot.id, summary: "Об аренде.", topics: ["аренда"], questions: [],
            modelID: "m")
        snapshot.title = "Title from metadata"
        snapshot.status = .ready
        try database.updatePipelineState(snapshot)

        let stored = try #require(try database.fetchSource(snapshot.id))
        #expect(stored.status == .ready)
        #expect(!stored.isSelected)
        #expect(stored.title == "Договор")
        #expect(stored.hasOwnTitle)
        #expect(stored.summary == "Об аренде.")
    }

    @Test func aRenamedSourceIsFoundByItsNewTitle() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try NotebookDatabase(directory: directory)
        let notebook = Notebook(title: "Тест")
        try database.insert(notebook)
        let source = NotebookSource(
            notebookID: notebook.id, kind: .markdown, title: "file", sha256: "x")
        try database.insert(source)
        let chunk = SourceChunk(
            ordinal: 0, sectionOrdinal: 0, kind: .text, text: "Пеня 0,1 %.", headingPath: "",
            pageFrom: nil, pageTo: nil, blockFrom: 0, blockTo: 1, tokens: 5, boxes: [])
        func index() throws {
            try database.replaceDocument(
                sourceID: source.id, sourceTitle: "file", pages: [], blocks: [], sections: [],
                chunks: [chunk])
        }
        func isFound() throws -> Bool {
            try !database.searchFullText(
                match: NotebookQuery.ftsExpression(for: "кузница"), sourceIDs: [source.id],
                limit: 5
            ).isEmpty
        }
        try index()
        #expect(try !isFound())
        try database.renameSource(source.id, to: "Кузница")
        #expect(try isFound())
        // Reading the file again keeps the user's title in the index.
        try index()
        #expect(try isFound())
    }

    /// A document without headings used to be summarized by its first pages.
    @Test func aLongSectionIsReadFromStartToEnd() {
        let text = (0..<4_000).map { "слово\($0)" }.joined(separator: " ")
        let parts = NotebookEnricher.parts(of: text)
        #expect(parts.count == NotebookEnricher.maxSectionParts)
        #expect(parts.first?.hasPrefix("слово0 ") == true)
        #expect(parts.last?.hasSuffix("слово3999") == true)
        #expect(NotebookEnricher.parts(of: "коротко") == ["коротко"])
    }

    @Test func clausesAreFoundByTheirNumbers() {
        let text = "4.1. Плата вносится до пятого числа.\n4.2. Пеня 0,1 %."
        #expect(NotebookAnswerer.clause("4.2", startsIn: text))
        #expect(!NotebookAnswerer.clause("4.3", startsIn: text))
        #expect(!NotebookAnswerer.clause("2", startsIn: text))
        #expect(!NotebookAnswerer.clause("4.2", startsIn: "См. пункт 4.2."))
    }

    // MARK: - HTML tables

    @Test func htmlTablesBecomePipeTables() {
        let html = """
            <p>До</p><table><tr><th>Год</th><th>Выручка</th></tr>
            <tr><td>2024</td><td>12 | 3</td></tr><tr><td colspan="2">Итого</td></tr></table>
            """
        let markdown = HTMLStructure.tables(in: html)
        #expect(markdown.contains("| Год | Выручка |\n| --- | --- |"))
        #expect(markdown.contains("| 2024 | 12 \\| 3 |"))
        #expect(markdown.contains("| Итого |  |"))
        let blocks = TextStructureParser.parse(HTMLStructure.markdown(from: html), isMarkdown: true)
        #expect(blocks.contains { $0.kind == .table })
    }

    // MARK: - OCR output

    @Test func ocrPostprocessingDropsImagesAndLoops() {
        let raw = """
            # Заголовок

            <img src="images/bbox_1_2_3_4.jpg" />

            <table><tr><td>a</td><td>b</td></tr><tr><td>1</td><td>2</td></tr></table>
            """ + String(repeating: "\nстрока", count: 12)
        let text = DocumentOCREngine.postprocess(raw)
        #expect(!text.contains("<img"))
        #expect(text.contains("| a | b |"))
        #expect(text.components(separatedBy: "строка").count - 1 == 3)
    }

    @Test func repeatedTailIsCut() {
        let text = "Нормальный текст страницы. " + String(repeating: "ab ", count: 60)
        let trimmed = DocumentOCREngine.trimRepeatedTail(text)
        #expect(trimmed.count < 60)
        #expect(trimmed.hasPrefix("Нормальный текст страницы."))
        let clean = "Обычный абзац без повторов, который не должен измениться при обработке."
        #expect(DocumentOCREngine.trimRepeatedTail(clean) == clean)
    }

    // MARK: - Guides

    @Test func guideParsingToleratesDrift() {
        let guide = NotebookEnricher.parseGuide(
            """
            SUMMARY: Отчёт о выручке за 2024 год.
            Рост связан с экспортом.
            TOPICS: выручка; экспорт, расходы
            QUESTIONS: Почему выросла выручка? | Какие расходы выросли?
            - Что изменилось в экспорте?
            """)
        #expect(guide.summary == "Отчёт о выручке за 2024 год. Рост связан с экспортом.")
        #expect(guide.topics == ["выручка", "экспорт", "расходы"])
        #expect(guide.questions.count == 3)
        #expect(guide.questions.last == "Что изменилось в экспорте?")
    }

    @Test func summariesLoseLabelsAndMarkers() {
        #expect(NotebookEnricher.clean("Summary: Текст раздела [1].") == "Текст раздела.")
    }

    // MARK: - Answering helpers

    @Test func sectionTitlesMatchNumbers() {
        #expect(NotebookAnswerer.title("3 Итоги", matches: "3"))
        #expect(NotebookAnswerer.title("Глава 3. Итоги", matches: "3"))
        #expect(NotebookAnswerer.title("Chapter 3", matches: "3"))
        #expect(!NotebookAnswerer.title("13 Итоги", matches: "3"))
        #expect(!NotebookAnswerer.title("Рост на 3 процента", matches: "3"))
    }

    @Test func boundaryTokenIsStablePerNotebook() {
        let id = UUID()
        #expect(NotebookAnswerer.boundaryToken(id) == NotebookAnswerer.boundaryToken(id))
        #expect(NotebookAnswerer.boundaryToken(id) != NotebookAnswerer.boundaryToken(UUID()))
    }

    @Test func citationMarkersBecomeLinks() {
        let id = UUID()
        let linked = NotebookCitationLinks.linked(
            "Факт [1] и [2], но не [3] и [ссылка](https://a.b).", messageID: id, numbers: [1, 2])
        #expect(linked.contains("[1](lamocite://\(id.uuidString)/1)"))
        #expect(linked.contains("[2](lamocite://\(id.uuidString)/2)"))
        #expect(linked.contains("[3] "))
        #expect(linked.contains("[ссылка](https://a.b)"))
        let url = URL(string: "lamocite://\(id.uuidString)/2")!
        #expect(NotebookCitationLinks.parse(url)?.0 == id)
        #expect(NotebookCitationLinks.parse(url)?.1 == 2)
    }

    @Test func citationsInTheTextAreDrawnAsCircledNumbers() {
        let id = UUID()
        let linked = NotebookCitationLinks.linked(
            "Факт [1], ещё [12] и [сайт](https://a.b).", messageID: id, numbers: [1, 12])
        let text = MarkdownInline.attributed(linked)
        #expect(String(text.characters) == "Факт ❶, ещё 12 и сайт.")
        let links = text.runs.compactMap(\.link)
        #expect(links.compactMap { NotebookCitationLinks.parse($0)?.1 }.prefix(2) == [1, 12])
        // Only the ordinary link is underlined.
        #expect(text.runs.filter { $0.underlineStyle != nil }.count == 1)
    }

    @Test(arguments: [
        (SourceKind.pdf, "a.pdf", SourceFormat.pdf), (.text, "b.XLSX", .table),
        (.text, "c.pptx", .slides), (.text, "d.epub", .book), (.text, "e.docx", .document),
        (.text, "f.txt", .text), (.image, "g.jpg", .photo),
    ])
    func aSourceIsCalledWhatItIs(kind: SourceKind, file: String, format: SourceFormat) {
        let source = NotebookSource(
            notebookID: UUID(), kind: kind, title: file, fileName: file, sha256: file)
        #expect(source.format == format)
    }

    @Test func aWebPageIsNamedByItsSite() {
        let source = NotebookSource(
            notebookID: UUID(), kind: .web, title: "Права",
            url: "https://www.example.com/rights?id=1", sha256: "1")
        #expect(source.brief == "example.com")
    }

    @Test func rerankerScoresAreNormalized() {
        #expect(RerankerService.normalized(0.7, kind: .normalizedRelevance) == 0.7)
        #expect(RerankerService.normalized(0, kind: .cosineSimilarity) == 0.5)
        #expect(abs(RerankerService.normalized(0, kind: .logit) - 0.5) < 1e-9)
    }

    // MARK: - Answer cleanup

    @Test func strayClosingThinkTagMovesTextToReasoning() {
        let split = AnswerCleanup.splitReasoning("план ответа…</think>Ответ [1].")
        #expect(split.reasoning == "план ответа…")
        #expect(split.answer == "Ответ [1].")
        #expect(AnswerCleanup.splitReasoning("Обычный ответ.").answer == "Обычный ответ.")
    }

    @Test func copiedPassageLabelsAreRemoved() {
        let text = "Отчёт · Глава 1 › Итоги — Выручка выросла на 12 %.\n- Отчёт · Глава 2: Расходы."
        let cleaned = AnswerCleanup.strippingCopiedLabels(text, titles: ["Отчёт"])
        #expect(cleaned == "Выручка выросла на 12 %.\n- Расходы.")
        #expect(AnswerCleanup.strippingCopiedLabels("Отчёт показывает рост.", titles: ["Отчёт"])
            == "Отчёт показывает рост.")
    }

    @Test func markersBetweenSentencesAreDropped() {
        let chunk = SourceChunk(
            ordinal: 0, sectionOrdinal: 0, kind: .text,
            text: "На 31 декабря 2024 года в компании работало 418 сотрудников.",
            headingPath: "", pageFrom: nil, pageTo: nil, blockFrom: 0, blockTo: 1, tokens: 20,
            boxes: [])
        let passage = NotebookPassage(
            number: 1,
            chunks: [RetrievedChunk(
                id: 1, sourceID: UUID(), sourceTitle: "Отчёт", sourceKind: .markdown,
                chunk: chunk, score: 1, coverage: 1)],
            score: 1)
        let verified = CitationVerifier.verify(
            answer: "В компании работало 418 сотрудников на 31 декабря 2024 года [1]. [4]\n\nИтог.",
            passages: [passage])
        #expect(!verified.text.contains("[4]"))
        #expect(verified.text.contains("[1]"))
    }

    @Test func bareHeadingPathsAreRemoved() {
        let text = "Годовой отчёт › Общие сведения: штат составлял 418 человек."
        #expect(AnswerCleanup.strippingCopiedLabels(text, titles: ["Отчёт"])
            == "штат составлял 418 человек.")
        let prose = "Вывод: выручка выросла."
        #expect(AnswerCleanup.strippingCopiedLabels(prose, titles: ["Отчёт"]) == prose)
    }

    @Test func labelsOfTitlesWithAColonAreRemoved() {
        let title = "Дневник: лето 2025"
        #expect(
            AnswerCleanup.strippingCopiedLabels(
                "\(title) · \(title) › Состав — Нас пятеро.", titles: [title]) == "Нас пятеро.")
        #expect(
            AnswerCleanup.strippingCopiedLabels(
                "\(title) · Состав — Нас пятеро.", titles: [title]) == "Нас пятеро.")
        // The title in a sentence of the answer stays.
        let prose = "\(title) рассказывает об экспедиции: их было пятеро."
        #expect(AnswerCleanup.strippingCopiedLabels(prose, titles: [title]) == prose)
    }

    @Test func exactLabelsAreRemovedAnywhere() {
        let labels: Set<String> = ["Договор · 5. Права сторон"]
        #expect(
            AnswerCleanup.strippingCopiedLabels(
                "Договор · 5. Права сторон\nЛампы меняет арендатор.", titles: ["Договор"],
                labels: labels) == "Лампы меняет арендатор.")
        #expect(
            AnswerCleanup.strippingCopiedLabels(
                "Да [1]. Договор · 5. Права сторон — Лампы меняет арендатор.",
                titles: ["Договор"], labels: labels) == "Да [1]. Лампы меняет арендатор.")
    }

    @Test func theLabelDoesNotRepeatTheTitle() {
        let chunk = SourceChunk(
            ordinal: 0, sectionOrdinal: 0, kind: .text, text: "т", headingPath: "Отчёт › Итоги",
            pageFrom: nil, pageTo: nil, blockFrom: 0, blockTo: 1, tokens: 1, boxes: [])
        let retrieved = RetrievedChunk(
            id: 1, sourceID: UUID(), sourceTitle: "Отчёт", sourceKind: .markdown,
            chunk: chunk, score: 1, coverage: 1)
        #expect(retrieved.label == "Отчёт · Итоги")
    }

    @Test func summarySentencesCiteSeveralPassages() {
        let claim: Set<String> = ["a", "b", "c", "d", "e", "f", "g", "h"]
        let passages: [Int: Set<String>] = [
            1: ["a", "b", "c", "x"], 2: ["e", "f", "g", "y"], 3: ["a", "z"],
        ]
        // No single passage covers half the claim; 1 and 2 together do.
        #expect(CitationVerifier.jointSupport(stems: claim, passageStems: passages) == [1, 2])
        #expect(
            CitationVerifier.jointSupport(stems: claim, passageStems: [1: ["a", "b"], 2: ["q"]])
                .isEmpty)
    }

    @Test func notSpecifiedCountsAsNotFound() {
        #expect(CitationVerifier.saysNotFound("Нет упоминания о зарплате инженеров в отчётах."))
        #expect(CitationVerifier.saysNotFound("Цвет логотипа в тексте не указан."))
        #expect(!CitationVerifier.saysNotFound("Выручка выросла на 19 %."))
    }

    @Test func boundaryEchoesAreRemoved() {
        let text = "Ответ [1].\n\n[END EXTERNAL DATA #NBA88CAD73]"
        #expect(AnswerCleanup.strippingBoundaryLines(text).trimmingCharacters(in: .whitespacesAndNewlines)
            == "Ответ [1].")
    }

    @Test func notFoundWalkIsTrimmed() {
        let walk = "В текстах нет информации о цвете логотипа.\n\nОбщие сведения — не упоминает цвет [1]."
        #expect(AnswerCleanup.leadingNotFound(walk) == "В текстах нет информации о цвете логотипа.")
        let partial = "Выручка выросла [1].\n\nО логотипе нет информации."
        #expect(AnswerCleanup.leadingNotFound(partial) == partial)
    }

    @Test func coreGraphicsRendererKeepsPageRotation() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        context.endPDFPage()
        context.closePDF()

        let document = try #require(PDFDocument(data: data as Data))
        document.page(at: 0)?.rotation = 90
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rotated-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(document.write(to: url))

        let cgDocument = try #require(CGPDFDocument(url as CFURL))
        let image = try #require(
            PDFPageRenderer.image(document: cgDocument, index: 0, maxPixelSize: 800))
        // A landscape page turned a quarter is drawn upright as portrait.
        #expect(image.width == 400)
        #expect(image.height == 800)
        #expect(PDFPageRenderer.image(document: cgDocument, index: 5, maxPixelSize: 800) == nil)
    }
}

