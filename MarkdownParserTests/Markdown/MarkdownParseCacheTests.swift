import Testing

@testable import LamoMLX

@MainActor
struct MarkdownParseCacheTests {
    @Test func appendingKeepsStableBlocks() {
        let cache = MarkdownParseCache()
        let first = cache.blocks(for: "Первый абзац\n\nВторой")
        #expect(first.count == 2)

        let second = cache.blocks(for: "Первый абзац\n\nВторой абзац стал длиннее")
        #expect(second.count == 2)
        guard case .paragraph(let firstText)? = second.first?.kind,
            case .paragraph(let secondText)? = second.last?.kind
        else {
            Issue.record("Expected two paragraphs")
            return
        }
        #expect(firstText == "Первый абзац")
        #expect(secondText == "Второй абзац стал длиннее")
    }

    @Test func changedPrefixReparsesEverything() {
        let cache = MarkdownParseCache()
        _ = cache.blocks(for: "# Старый заголовок\n\nТекст")
        let blocks = cache.blocks(for: "# Новый заголовок\n\nТекст")
        guard case .heading(level: 1, text: let text)? = blocks.first?.kind else {
            Issue.record("Expected a heading")
            return
        }
        #expect(text == "Новый заголовок")
    }
}
