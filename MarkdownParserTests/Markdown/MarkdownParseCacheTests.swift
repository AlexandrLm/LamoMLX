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

    @Test func stableBoundaryAdvancesPastUnicodeAndCodeFence() {
        let cache = MarkdownParseCache()
        let paragraph = "Привет 👩🏽‍💻 cafe\u{301}"
        let openFence = paragraph + "\n\n```swift\nlet value = 1\n\n"
        let closedFence = openFence + "print(value)\n```\n\n"

        _ = cache.blocks(for: openFence)
        _ = cache.blocks(for: closedFence)
        let blocks = cache.blocks(for: closedFence + "Следующий абзац")

        #expect(blocks.map(\.id) == [0, 1, 2])
        guard case .paragraph(let first)? = blocks.first?.kind,
            case .code(let language, let code)? = blocks.dropFirst().first?.kind,
            case .paragraph(let last)? = blocks.last?.kind
        else {
            Issue.record("Expected a code block between two paragraphs")
            return
        }
        #expect(first == paragraph)
        #expect(language == "swift")
        #expect(code == "let value = 1\n\nprint(value)")
        #expect(last == "Следующий абзац")
    }
}
