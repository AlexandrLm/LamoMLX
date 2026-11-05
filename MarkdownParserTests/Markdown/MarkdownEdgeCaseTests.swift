import Testing

@testable import LamoMLX

@MainActor
struct MarkdownEdgeCaseTests {
    @Test func longerOpeningFenceNeedsAMatchingClose() {
        let blocks = MarkdownParser.parse("````swift\ncode\n```\nstill code\n````")
        #expect(blocks.count == 1)
        guard case .code(let language, let code)? = blocks.first?.kind else {
            Issue.record("Expected a code block")
            return
        }
        #expect(language == "swift")
        #expect(code == "code\n```\nstill code")
    }

    @Test func mixedFenceMarkersDoNotCloseEachOther() {
        let blocks = MarkdownParser.parse("```\ncode\n~~~\nstill code\n```")
        #expect(blocks.count == 1)
        guard case .code(_, let code)? = blocks.first?.kind else {
            Issue.record("Expected a code block")
            return
        }
        #expect(code == "code\n~~~\nstill code")
    }

    @Test func escapedPipeStaysInsideATableCell() {
        let blocks = MarkdownParser.parse("| a \\| b | c |\n| --- | --- |\n| 1 | 2 |")
        guard case .table(let table)? = blocks.first?.kind else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.header == ["a | b", "c"])
        #expect(table.rows.count == 1)
        #expect(table.rows.first == ["1", "2"])
    }
}
