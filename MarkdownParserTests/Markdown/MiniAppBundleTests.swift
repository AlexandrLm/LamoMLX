import Testing

@testable import LamoMLX

struct MiniAppBundleTests {
    @Test func separateHTMLCSSAndJSBlocksFormOneApp() throws {
        let bundle = try #require(
            MiniAppBundle(blocks: [
                MarkdownBlock(
                    id: 1,
                    kind: .code(
                        language: "html",
                        code: "<div id=\"app\"></div>")),
                MarkdownBlock(
                    id: 2,
                    kind: .code(
                        language: "css",
                        code: "#app { color: red; }")),
                MarkdownBlock(
                    id: 3,
                    kind: .code(
                        language: "javascript",
                        code: "document.querySelector('#app').textContent = 'ok'")),
            ]))

        #expect(bundle.firstBlockID == 1)
        #expect(bundle.memberBlockIDs == Set([1, 2, 3]))
        #expect(bundle.summary == "HTML + CSS + JS")
        #expect(bundle.page.contains("#app { color: red; }"))
        #expect(bundle.page.contains("querySelector"))
    }

    @Test func htmlWithOnlyStylesStillFormsAnApp() throws {
        let bundle = try #require(
            MiniAppBundle(blocks: [
                MarkdownBlock(
                    id: 4,
                    kind: .code(language: "html", code: "<main>Hi</main>")),
                MarkdownBlock(
                    id: 5,
                    kind: .code(language: "css", code: "main { color: red; }")),
            ]))

        #expect(bundle.summary == "HTML + CSS")
        #expect(bundle.scripts.isEmpty)
    }

    @Test func multipleHTMLBlocksAreTooAmbiguousToCombine() {
        let blocks = [
            MarkdownBlock(
                id: 1,
                kind: .code(language: "html", code: "<div>One</div>")),
            MarkdownBlock(
                id: 2,
                kind: .code(language: "css", code: "div { color: red; }")),
            MarkdownBlock(
                id: 3,
                kind: .code(language: "html", code: "<div>Two</div>")),
        ]

        #expect(MiniAppBundle(blocks: blocks) == nil)
    }

    @Test func stylesWithoutHTMLDoNotFormAnApp() {
        let blocks = [
            MarkdownBlock(
                id: 1,
                kind: .code(language: "css", code: "div { color: red; }")),
            MarkdownBlock(
                id: 2,
                kind: .code(language: "js", code: "console.log('hi')")),
        ]

        #expect(MiniAppBundle(blocks: blocks) == nil)
    }
}
