import Testing

@testable import LamoMLX

struct WebSearchFallbackTests {
    @Test func duckDuckGoClassesAreParsed() {
        let html = """
            <div class="result result--web">
            <a class="result__a" href="https://example.com/page">Заголовок</a>
            <a class="result__snippet">Краткое описание</a>
            </div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.title == "Заголовок")
        #expect(hits.first?.url == "https://example.com/page")
        #expect(hits.first?.snippet == "Краткое описание")
    }

    @Test func genericLinksAreUsedWhenClassesChange() {
        let html = """
            <div><a href="https://example.com/news">Новость дня</a></div>
            <div><a href="https://example.com/news">Дубль</a></div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.title == "Новость дня")
    }
}
