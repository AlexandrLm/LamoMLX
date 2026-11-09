import SwiftUI
import Testing

@testable import LamoMLX

@MainActor
struct MarkdownFormattingTests {

    // MARK: - Task lists

    @Test func taskListItemsCarryCheckboxState() {
        let blocks = MarkdownParser.parse("- [ ] open\n- [x] done\n- plain")

        guard case .bulletList(let items)? = blocks.first?.kind else {
            Issue.record("Expected a bullet list")
            return
        }

        #expect(items.map(\.checked) == [false, true, nil] as [Bool?])
        #expect(items.map(\.text) == ["open", "done", "plain"])
    }

    @Test func taskMarkerNeedsASpaceAfterTheBracket() {
        let blocks = MarkdownParser.parse("- [x]done")

        guard case .bulletList(let items)? = blocks.first?.kind else {
            Issue.record("Expected a bullet list")
            return
        }

        #expect(items.first?.checked == nil)
        #expect(items.first?.text == "[x]done")
    }

    // MARK: - Headings

    @Test func setextHeadingsAreRecognized() throws {
        let blocks = MarkdownParser.parse("Title\n===\n\nSubtitle\n---")
        #expect(blocks.count == 2)

        let first = try #require(blocks.first)
        let second = try #require(blocks.dropFirst().first)
        guard case .heading(let firstLevel, let firstText) = first.kind else {
            Issue.record("Expected a setext H1")
            return
        }
        #expect(firstLevel == 1)
        #expect(firstText == "Title")

        guard case .heading(let secondLevel, let secondText) = second.kind else {
            Issue.record("Expected a setext H2")
            return
        }
        #expect(secondLevel == 2)
        #expect(secondText == "Subtitle")
    }

    @Test func atxClosingSequenceIsStripped() {
        let blocks = MarkdownParser.parse("## Раздел ##")

        guard case .heading(let level, let text)? = blocks.first?.kind else {
            Issue.record("Expected a heading")
            return
        }

        #expect(level == 2)
        #expect(text == "Раздел")
    }

    @Test func trailingHashWithoutSpaceStaysInHeadingText() {
        let blocks = MarkdownParser.parse("# C#")

        guard case .heading(_, let text)? = blocks.first?.kind else {
            Issue.record("Expected a heading")
            return
        }

        #expect(text == "C#")
    }

    // MARK: - Tables

    @Test func tableWithoutOuterPipesIsRecognized() {
        let blocks = MarkdownParser.parse("A | B\n--- | ---\n1 | 2")

        guard case .table(let table)? = blocks.first?.kind else {
            Issue.record("Expected a table")
            return
        }

        #expect(table.header == ["A", "B"])
        #expect(table.alignments == [.leading, .leading])
        #expect(table.rows == [["1", "2"]])
    }

    @Test func pipeInsideCodeSpanStaysInOneCell() {
        let blocks = MarkdownParser.parse(
            "| Code | Value |\n| --- | --- |\n| `a | b` | 1 |")

        guard case .table(let table)? = blocks.first?.kind else {
            Issue.record("Expected a table")
            return
        }

        #expect(table.header == ["Code", "Value"])
        #expect(table.rows == [["`a | b`", "1"]])
    }

    @Test func doubleBacktickCodeSpanKeepsPipeInOneCell() {
        let blocks = MarkdownParser.parse(
            "| Code | Value |\n| --- | --- |\n| ``a | b`` | 1 |")

        guard case .table(let table)? = blocks.first?.kind else {
            Issue.record("Expected a table")
            return
        }

        #expect(table.rows == [["``a | b``", "1"]])
    }

    @Test func lineBreakTagsBecomeNewlinesInCells() {
        let blocks = MarkdownParser.parse("| A |\n| --- |\n| one<br>two |")

        guard case .table(let table)? = blocks.first?.kind else {
            Issue.record("Expected a table")
            return
        }

        #expect(table.rows == [["one\ntwo"]])
    }

    // MARK: - Nesting

    @Test func fourSpaceIndentationIsOneLevel() {
        let blocks = MarkdownParser.parse("- zero\n    - one\n        - two")

        guard case .bulletList(let items)? = blocks.first?.kind else {
            Issue.record("Expected a bullet list")
            return
        }

        #expect(items.map(\.depth) == [0, 1, 2])
    }

    // MARK: - Incremental parsing

    @Test func looseListStaysWholeDuringStreaming() {
        let cache = MarkdownParseCache()
        _ = cache.blocks(for: "- one\n\n- two\n\n")

        let blocks = cache.blocks(for: "- one\n\n- two\n\n- three")
        #expect(blocks.count == 1)

        guard case .bulletList(let items)? = blocks.first?.kind else {
            Issue.record("Expected one bullet list")
            return
        }
        #expect(items.count == 3)
        #expect(items.map(\.text) == ["one", "two", "three"])
    }

    @Test func paragraphStaysWholeWhileStreaming() {
        let cache = MarkdownParseCache()
        let first = cache.blocks(for: "Первый абзац")
        #expect(first.count == 1)

        let second = cache.blocks(for: "Первый абзац продолжается")
        guard case .paragraph(let text)? = second.first?.kind else {
            Issue.record("Expected a paragraph")
            return
        }
        #expect(text == "Первый абзац продолжается")
    }

    // MARK: - Inline

    @Test func strikethroughIsAppliedWithoutDelimiters() {
        let attributed = MarkdownInline.attributed("до ~~удалено~~ после")
        #expect(String(attributed.characters) == "до удалено после")
        #expect(attributed.runs.contains { $0.strikethroughStyle != nil })
    }

    @Test func longBareURLLinksShowOnlyTheirHost() {
        let url = "https://www.aerotime.aero/articles/florida-learjet-crash-nine-killed-icing-turbulence"
        let attributed = MarkdownInline.attributed("Источник: \(url)")
        let text = String(attributed.characters)

        #expect(text == "Источник: aerotime.aero", "Actual text: \(text.debugDescription)")
        #expect(
            attributed.runs.contains { $0.link?.absoluteString == url },
            "Actual links: \(attributed.runs.compactMap(\.link).map(\.absoluteString))"
        )
    }

    @Test func namedMarkdownLinksKeepTheirLabel() {
        let attributed = MarkdownInline.attributed(
            "[CNN](https://www.cnn.com/2026/11/03/us/florida-plane-crash-learjet)"
        )

        #expect(String(attributed.characters) == "CNN")
    }

    @Test func strikethroughDoesNotTouchInlineCode() {
        let attributed = MarkdownInline.attributed("`~~code~~` и ~~текст~~")
        #expect(String(attributed.characters) == "~~code~~ и текст")
    }

    // MARK: - Syntax highlighting

    @Test func highlighterKeepsTextAndColorsTokens() {
        let code = "let answer = 42 // life"
        let attributed = MarkdownSyntaxHighlighter.attributed(code, language: "swift")

        #expect(String(attributed.characters) == code)

        let colored = attributed.runs.filter { $0.foregroundColor != nil }.count
        #expect(colored >= 3)
    }

    @Test func highlighterNeverChangesSupportedLanguages() {
        let code = """
            let value = "text" // comment
            <h1 class="title">Title</h1>
            SELECT * FROM table WHERE id = 1;
            key: "value" # note
            body { color: #FFAA00; }
            """

        let languages = [
            "swift", "python", "javascript", "typescript", "json", "bash",
            "sql", "yaml", "html", "css", "rust", "go", "java", "kotlin",
            "c", "cpp", "ruby", "markdown", nil,
        ]

        for language in languages {
            let attributed = MarkdownSyntaxHighlighter.attributed(code, language: language)
            #expect(String(attributed.characters) == code)
        }
    }

    @Test func unterminatedStringStopsAtTheLineEnd() {
        let code = "let value = \"unterminated\nlet next = 1"
        let attributed = MarkdownSyntaxHighlighter.attributed(code, language: "swift")
        #expect(String(attributed.characters) == code)
    }
}
