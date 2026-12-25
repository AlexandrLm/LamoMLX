import Compression
import Foundation
import Testing

@testable import LamoMLX

/// Office files are built here from their XML: a fixture written by Word would
/// hide what is being tested.
struct OfficeDocumentTests {
    // MARK: - Word

    @Test func wordKeepsHeadingsTablesAndClauseNumbers() throws {
        let numbering = """
            <w:numbering xmlns:w="w">
              <w:abstractNum w:abstractNumId="7">
                <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl>
                <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1.%2."/></w:lvl>
              </w:abstractNum>
              <w:num w:numId="3"><w:abstractNumId w:val="7"/></w:num>
            </w:numbering>
            """
        let styles = """
            <w:styles xmlns:w="w">
              <w:style w:type="paragraph" w:styleId="1"><w:name w:val="heading 1"/></w:style>
              <w:style w:type="paragraph" w:styleId="Mine"><w:name w:val="Мой"/><w:basedOn w:val="1"/></w:style>
            </w:styles>
            """
        func paragraph(_ text: String, level: Int? = nil, style: String? = nil) -> String {
            let list = level.map {
                "<w:numPr><w:ilvl w:val=\"\($0)\"/><w:numId w:val=\"3\"/></w:numPr>"
            } ?? ""
            let name = style.map { "<w:pStyle w:val=\"\($0)\"/>" } ?? ""
            return "<w:p><w:pPr>\(name)\(list)</w:pPr><w:r><w:t xml:space=\"preserve\">\(text)</w:t></w:r></w:p>"
        }
        let body = [
            paragraph("Предмет договора", level: 0, style: "1"),
            paragraph("Помещение передаётся в аренду.", level: 1),
            paragraph("Арендная плата", level: 0, style: "Mine"),
            paragraph("Плата составляет 94 600 рублей.", level: 1),
            // A tracked deletion is not part of the text any more.
            "<w:p><w:r><w:t>Плата вносится </w:t></w:r><w:del><w:r><w:delText>10</w:delText><w:t>10</w:t></w:r></w:del><w:ins><w:r><w:t>5-го числа.</w:t></w:r></w:ins></w:p>",
            "<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Месяц</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Сумма</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p><w:r><w:t>Март</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>94 600</w:t></w:r></w:p></w:tc></w:tr></w:tbl>",
        ].joined()
        let document = try extract(
            "docx",
            [
                "word/document.xml":
                    "<w:document xmlns:w=\"w\"><w:body>\(body)</w:body></w:document>",
                "word/numbering.xml": numbering, "word/styles.xml": styles,
            ])
        #expect(
            document.blocks.map(\.text) == [
                "1. Предмет договора", "1.1. Помещение передаётся в аренду.",
                "2. Арендная плата", "2.1. Плата составляет 94 600 рублей.",
                "Плата вносится 5-го числа.",
                "| Месяц | Сумма |\n| --- | --- |\n| Март | 94 600 |",
            ])
        #expect(
            document.blocks.map(\.kind) == [
                .heading, .listItem, .heading, .listItem, .paragraph, .table,
            ])
    }

    @Test(arguments: [
        (4, "russianLower", "г"), (28, "lowerLetter", "bb"), (14, "upperRoman", "XIV"),
        (7, "decimal", "7"),
    ])
    func wordNumberFormats(value: Int, format: String, expected: String) {
        #expect(WordDocument.Numbering.string(value, format: format) == expected)
    }

    @Test func openDocumentKeepsTheOrderOfSpans() throws {
        let document = try extract(
            "odt",
            [
                "content.xml": """
                    <o:document-content xmlns:o="o" xmlns:t="t"><o:body><o:text>
                      <t:h t:outline-level="2">Итоги</t:h>
                      <t:p>Выручка <t:span>выросла</t:span> на<t:s/>19 %.</t:p>
                      <t:list><t:list-item><t:p>Экспорт</t:p></t:list-item></t:list>
                    </o:text></o:body></o:document-content>
                    """
            ])
        #expect(document.blocks.map(\.text) == ["Итоги", "Выручка выросла на 19 %.", "- Экспорт"])
        #expect(document.blocks.first?.level == 2)
    }

    // MARK: - Slides, sheets, books

    @Test func slidesFollowThePresentationOrder() throws {
        func slide(_ title: String, _ text: String) -> String {
            """
            <p:sld xmlns:p="p" xmlns:a="a"><p:cSld><p:spTree>
              <p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>\(title)</a:t></a:r></a:p></p:txBody></p:sp>
              <p:sp><p:nvSpPr><p:nvPr><p:ph type="sldNum"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:fld><a:t>9</a:t></a:fld></a:p></p:txBody></p:sp>
              <p:sp><p:nvSpPr><p:nvPr/></p:nvSpPr><p:txBody><a:p><a:r><a:t>\(text)</a:t></a:r></a:p></p:txBody></p:sp>
            </p:spTree></p:cSld></p:sld>
            """
        }
        let document = try extract(
            "pptx",
            [
                "ppt/presentation.xml": """
                    <p:presentation xmlns:p="p" xmlns:r="r"><p:sldIdLst>
                    <p:sldId id="256" r:id="rId2"/><p:sldId id="257" r:id="rId1"/></p:sldIdLst></p:presentation>
                    """,
                "ppt/_rels/presentation.xml.rels": """
                    <Relationships><Relationship Id="rId1" Type="x/slide" Target="slides/slide1.xml"/>
                    <Relationship Id="rId2" Type="x/slide" Target="slides/slide2.xml"/></Relationships>
                    """,
                "ppt/slides/slide1.xml": slide("Планы", "Вторая линия сборки."),
                "ppt/slides/slide2.xml": slide("Итоги", "Выручка 2,8 млрд."),
                "ppt/slides/_rels/slide2.xml.rels": """
                    <Relationships><Relationship Id="rId1" Type="x/notesSlide" Target="../notesSlides/n1.xml"/></Relationships>
                    """,
                "ppt/notesSlides/n1.xml": """
                    <p:notes xmlns:p="p" xmlns:a="a"><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="body"/></p:nvPr></p:nvSpPr>
                    <p:txBody><a:p><a:r><a:t>Рассказать про экспорт</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>
                    """,
            ])
        #expect(
            document.blocks.map(\.text) == [
                "Итоги", "Выручка 2,8 млрд.", "Заметки к слайду: Рассказать про экспорт", "Планы",
                "Вторая линия сборки.",
            ])
        #expect(document.blocks.map(\.page) == [0, 0, 0, 1, 1])
        #expect(document.pages.count == 2)
    }

    @Test func spreadsheetsShowDatesPercentsAndGaps() throws {
        let document = try extract(
            "xlsx",
            [
                "xl/workbook.xml": """
                    <workbook xmlns:r="r"><sheets><sheet name="Продажи" sheetId="1" r:id="rId1"/>
                    <sheet name="Черновик" sheetId="2" state="hidden" r:id="rId1"/></sheets></workbook>
                    """,
                "xl/_rels/workbook.xml.rels": """
                    <Relationships><Relationship Id="rId1" Type="x/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
                    """,
                "xl/sharedStrings.xml":
                    "<sst><si><t>Дата</t></si><si><r><t>До</t></r><r><t>ля</t></r></si><si><t>Сумма</t></si></sst>",
                "xl/styles.xml":
                    "<styleSheet><cellXfs><xf numFmtId=\"0\"/><xf numFmtId=\"14\"/><xf numFmtId=\"9\"/></cellXfs></styleSheet>",
                "xl/worksheets/sheet1.xml": """
                    <worksheet><sheetData>
                    <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="D1" t="s"><v>2</v></c></row>
                    <row r="2"><c r="A2" s="1"><v>45658</v></c><c r="B2" s="2"><v>0.27</v></c><c r="D2"><v>0.30000000000000004</v></c></row>
                    </sheetData></worksheet>
                    """,
            ])
        #expect(
            document.blocks.map(\.text) == [
                "Продажи",
                "| Дата | Доля | Сумма |\n| --- | --- | --- |\n| 2025-01-01 | 27 % | 0.3 |",
            ])
    }

    @Test func booksFollowTheSpine() throws {
        let document = try extract(
            "epub",
            [
                "META-INF/container.xml":
                    "<container><rootfiles><rootfile full-path=\"OEBPS/book.opf\"/></rootfiles></container>",
                "OEBPS/book.opf": """
                    <package xmlns:dc="dc"><metadata><dc:title>Ветер</dc:title></metadata>
                    <manifest><item id="b" href="two.xhtml"/><item id="a" href="text/one.xhtml"/></manifest>
                    <spine><itemref idref="a"/><itemref idref="b"/></spine></package>
                    """,
                "OEBPS/text/one.xhtml":
                    "<html><body><h1>Глава первая</h1><p>Шёл снег.</p></body></html>",
                "OEBPS/two.xhtml":
                    "<html><body><h1>Глава вторая</h1><p>Снег растаял.</p></body></html>",
            ])
        #expect(document.title == "Ветер")
        #expect(
            document.blocks.map(\.text) == [
                "Глава первая", "Шёл снег.", "Глава вторая", "Снег растаял.",
            ])
    }

    // MARK: - Text files

    @Test func semicolonsAndQuotesInCSV() throws {
        let blocks = try #require(
            DelimitedTable.blocks("Город;Доход\n\"Тула; центр\";\"1,5\"\nОрёл;\"сказал \"\"да\"\"\"\n"))
        #expect(
            blocks.map(\.text) == [
                "| Город | Доход |\n| --- | --- |\n| Тула; центр | 1,5 |\n| Орёл | сказал \"да\" |"
            ])
        #expect(DelimitedTable.blocks("Просто строка\nи ещё одна") == nil)
    }

    /// On iPhone a Word file was read as Windows-1251 text and became a source
    /// full of "PK•n™]‰".
    @Test func bytesThatAreNotTextAreRefused() throws {
        let archive = zip(["word/document.xml": String(repeating: "Договор ", count: 200)])
        #expect(FileTextExtractor.decode(archive) == nil)
        #expect(FileTextExtractor.decode(Data("Привет, мир".utf8)) == "Привет, мир")
        let old = try #require("Привет, мир".data(using: .windowsCP1251))
        #expect(FileTextExtractor.decode(old) == "Привет, мир")
        #expect(throws: NotebookIngestionError.self) {
            try extract("docx", raw: Data("не архив".utf8))
        }
    }

    @Test func unwrappedLinesAreParagraphs() {
        let long = String(repeating: "Очень длинный абзац без переносов. ", count: 10)
        let blocks = TextStructureParser.parse("\(long)\n\(long)конец.", isMarkdown: false)
        #expect(blocks.count == 2)
        let wrapped = TextStructureParser.parse(
            "первая строка абзаца\nи его вторая строка.", isMarkdown: false)
        #expect(wrapped.count == 1)
    }

    @Test func longCodeKeepsItsLines() {
        let line = "    let value = compute(first, second) // отступ"
        let parts = Chunker.splitLines(Array(repeating: line, count: 80).joined(separator: "\n"))
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.components(separatedBy: "\n").allSatisfy { $0 == line } })
        #expect(parts.map { $0.components(separatedBy: "\n").count }.reduce(0, +) == 80)
    }

    // MARK: - Archives

    @Test func damagedArchivesFailWithoutCrashing() throws {
        let archive = zip(["word/document.xml": String(repeating: "данные ", count: 500)])
        for length in stride(from: 0, to: archive.count, by: 7) {
            let cut = archive.prefix(length)
            _ = try? ZipArchive(data: Data(cut)).contents(of: "word/document.xml")
        }
        for index in stride(from: 0, to: archive.count, by: 3) {
            var bytes = archive
            bytes[index] ^= 0xFF
            _ = try? ZipArchive(data: bytes).contents(of: "word/document.xml")
        }
        #expect(try ZipArchive(data: archive).contents(of: "word/document.xml") != nil)
    }

    // MARK: - Helpers

    private func extract(_ ext: String, _ parts: [String: String]) throws -> ExtractedDocument {
        try extract(ext, raw: zip(parts))
    }

    @discardableResult
    private func extract(_ ext: String, raw: Data) throws -> ExtractedDocument {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + "." + ext)
        try raw.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(SourceExtractor.kind(for: url) == .text)
        return try FileTextExtractor.extract(url: url, kind: .text, title: "Файл")
    }

    /// Deflated entries, as every office program writes them.
    private func zip(_ parts: [String: String]) -> Data {
        var body = Data()
        var directory = Data()
        func append(_ value: Int, _ bytes: Int, to data: inout Data) {
            for shift in 0..<bytes { data.append(UInt8((value >> (8 * shift)) & 0xFF)) }
        }
        for (name, text) in parts.sorted(by: { $0.key < $1.key }) {
            let content = Array(text.utf8)
            var packed = [UInt8](repeating: 0, count: content.count + 64)
            let size = compression_encode_buffer(
                &packed, packed.count, content, content.count, nil, COMPRESSION_ZLIB)
            // Text too short to shrink is stored.
            let isPacked = size > 0
            let payload = isPacked ? Array(packed.prefix(size)) : content
            let offset = body.count
            for isLocal in [true, false] {
                var header = Data()
                append(isLocal ? 0x0403_4B50 : 0x0201_4B50, 4, to: &header)
                if !isLocal { append(20, 2, to: &header) }
                append(20, 2, to: &header)
                append(0, 2, to: &header)
                append(isPacked ? 8 : 0, 2, to: &header)
                append(0, 8, to: &header)
                append(payload.count, 4, to: &header)
                append(content.count, 4, to: &header)
                append(name.utf8.count, 2, to: &header)
                append(0, 2, to: &header)
                if !isLocal {
                    append(0, 10, to: &header)
                    append(offset, 4, to: &header)
                }
                header.append(contentsOf: name.utf8)
                if isLocal {
                    body.append(header)
                    body.append(contentsOf: payload)
                } else {
                    directory.append(header)
                }
            }
        }
        var archive = body + directory
        append(0x0605_4B50, 4, to: &archive)
        append(0, 4, to: &archive)
        append(parts.count, 2, to: &archive)
        append(parts.count, 2, to: &archive)
        append(directory.count, 4, to: &archive)
        append(body.count, 4, to: &archive)
        append(0, 2, to: &archive)
        return archive
    }
}
