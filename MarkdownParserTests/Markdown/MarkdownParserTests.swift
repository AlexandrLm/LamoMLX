import Testing

@testable import LamoMLX

@MainActor
struct MarkdownParserTests {

    // MARK: - Code fences

    @Test func unterminatedFenceIsCode() {
        let blocks = MarkdownParser.parse("```swift\nlet value = 1")
        #expect(blocks.count == 1)
        guard case .code(let language, let code)? = blocks.first?.kind else {
            Issue.record("Expected a code block")
            return
        }
        #expect(language == "swift")
        #expect(code == "let value = 1")
    }

    @Test func closedFenceKeepsFollowingParagraph() {
        let blocks = MarkdownParser.parse("```\ncode\n```\nafter")
        #expect(blocks.count == 2)
        guard case .code(_, let code)? = blocks.first?.kind else {
            Issue.record("Expected a code block")
            return
        }
        #expect(code == "code")
        guard case .paragraph(let text)? = blocks.last?.kind else {
            Issue.record("Expected a paragraph")
            return
        }
        #expect(text == "after")
    }

    @Test func codeFencePathIsKeptForProjectFiles() {
        let blocks = MarkdownParser.parse(
            "```js path=\"src/app.js\"\nconst value = 1\n```")
        #expect(blocks.count == 1)
        #expect(blocks.first?.filePath == "src/app.js")

        guard case .code(let language, let code)? = blocks.first?.kind else {
            Issue.record("Expected a code block")
            return
        }
        #expect(language == "js")
        #expect(code == "const value = 1")
        #expect(MarkdownParser.filePath(in: "css file='styles.css'") == "styles.css")
    }

    // MARK: - Lists

    @Test func numberedListKeepsExplicitNumbers() {
        let blocks = MarkdownParser.parse("1. one\n\n2. two\n\n3. three")
        #expect(blocks.count == 1)
        guard case .numberedList(let items)? = blocks.first?.kind else {
            Issue.record("Expected a numbered list")
            return
        }
        #expect(items.map(\.number) == [1, 2, 3])
    }

    @Test func boldTextIsNotAList() {
        let blocks = MarkdownParser.parse("**жирный** текст")
        #expect(blocks.count == 1)
        guard case .paragraph(let text)? = blocks.first?.kind else {
            Issue.record("Expected a paragraph")
            return
        }
        #expect(text == "**жирный** текст")
    }

    @Test func nestedItemsGetDepth() {
        let blocks = MarkdownParser.parse(
            "- zero\n  - one\n    - two\n      - three\n        - four")
        guard case .bulletList(let items)? = blocks.first?.kind else {
            Issue.record("Expected a bullet list")
            return
        }
        #expect(items.map(\.depth) == [0, 1, 2, 3, 3])
    }

    // MARK: - Rules and headings

    @Test func rulesAreNotLists() throws {
        let blocks = MarkdownParser.parse("* * *\n\n---\n\n- пункт")
        #expect(blocks.count == 3)
        let first = try #require(blocks.first)
        let second = try #require(blocks.dropFirst().first)
        let third = try #require(blocks.dropFirst(2).first)
        if case .rule = first.kind {} else {
            Issue.record("Expected a rule for * * *")
        }
        if case .rule = second.kind {} else {
            Issue.record("Expected a rule for ---")
        }
        if case .bulletList(let items) = third.kind {
            #expect(items.count == 1)
        } else {
            Issue.record("Expected a bullet list for - пункт")
        }
    }

    @Test func headingsNeedASpace() throws {
        let blocks = MarkdownParser.parse("# H1\n###### H6\n#no")
        #expect(blocks.count == 3)
        let first = try #require(blocks.first)
        let second = try #require(blocks.dropFirst().first)
        let third = try #require(blocks.dropFirst(2).first)
        guard case .heading(let firstLevel, let firstText) = first.kind else {
            Issue.record("Expected H1")
            return
        }
        #expect(firstLevel == 1)
        #expect(firstText == "H1")

        guard case .heading(let lastLevel, let lastText) = second.kind else {
            Issue.record("Expected H6")
            return
        }
        #expect(lastLevel == 6)
        #expect(lastText == "H6")

        guard case .paragraph(let text) = third.kind else {
            Issue.record("Expected #no to stay a paragraph")
            return
        }
        #expect(text == "#no")
    }

    // MARK: - Normalization and empty input

    @Test func lineEndingsAreNormalized() {
        let blocks = MarkdownParser.parse("first\r\nsecond\r\rlast")
        let paragraphs = blocks.compactMap { block -> String? in
            guard case .paragraph(let text) = block.kind else { return nil }
            return text
        }
        #expect(paragraphs == ["first\nsecond", "last"])
    }

    @Test func whitespaceOnlyInputProducesNoBlocks() {
        #expect(MarkdownParser.parse("").isEmpty)
        #expect(MarkdownParser.parse("   \n\t\n  ").isEmpty)
    }

    // MARK: - Tables

    @Test func tableIsParsedWithHeaderAndRows() {
        let blocks = MarkdownParser.parse(
            "| Город | Население |\n| --- | ---: |\n| Канберра | 430 000 |\n| Сидней | 5 300 000 |")
        #expect(blocks.count == 1)
        guard
            let first = blocks.first,
            case .table(let table) = first.kind
        else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.header == ["Город", "Население"])
        #expect(table.alignments == [.leading, .trailing])
        #expect(table.rows == [["Канберра", "430 000"], ["Сидней", "5 300 000"]])
    }

    @Test func tableColumnAlignmentIsParsed() {
        let blocks = MarkdownParser.parse(
            "| A | B | C |\n| :--- | :---: | ---: |\n| 1 | 2 | 3 |")
        guard
            let first = blocks.first,
            case .table(let table) = first.kind
        else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.alignments == [.leading, .center, .trailing])
    }

    @Test func tableEndsAtBlankLineAndKeepsFollowingParagraph() {
        let blocks = MarkdownParser.parse(
            "| A | B |\n| --- | --- |\n| 1 | 2 |\n\nПосле таблицы")

        #expect(blocks.count == 2)
        guard case .table(let table)? = blocks.first?.kind else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.rows == [["1", "2"]])

        guard case .paragraph(let text)? = blocks.last?.kind else {
            Issue.record("Expected a paragraph after the table")
            return
        }
        #expect(text == "После таблицы")
    }

    @Test func tableRowsArePaddedToHeaderWidth() {
        let blocks = MarkdownParser.parse("| A | B | C |\n| - | - | - |\n| 1 |")
        guard
            let first = blocks.first,
            case .table(let table) = first.kind
        else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.header.count == 3)
        #expect(table.rows == [["1", "", ""]])
        #expect(table.value(row: 0, column: 2) == "")
        #expect(table.value(row: 9, column: 0) == "")
    }
}
