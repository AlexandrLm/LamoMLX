import Foundation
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

    @Test func classOrderAndExtraClassesAreAccepted() {
        let html = """
            <div class="result result--web">
            <a href="https://example.com/page" class="result__a js-result-title-link"><b>Заголовок</b></a>
            <a href="https://example.com/page" class="result__snippet extra">Описание &amp; ещё</a>
            </div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.title == "Заголовок")
        #expect(hits.first?.snippet == "Описание & ещё")
    }

    @Test func singleQuotedAttributesAreParsed() {
        let html = """
            <div class='result result--web'>
            <a class='result__a' href='https://example.com/b'>Заголовок</a>
            <a class='result__snippet'>Сниппет</a>
            </div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.url == "https://example.com/b")
    }

    @Test func adsAreSkipped() {
        let html = """
            <div class="result result--ad">
            <a class="result__a" href="https://ads.example/">Реклама</a>
            </div>
            <div class="result result--web">
            <a class="result__a" href="https://example.com/organic">Органика</a>
            </div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.title == "Органика")
    }

    @Test func duckDuckGoRedirectIsUnwrapped() {
        let html = """
            <div class="result result--web">
            <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fpage&amp;rut=abc">Ссылка</a>
            </div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.first?.url == "https://example.com/page")
    }

    @Test func trackingAndWWWAreDeduplicated() {
        let html = """
            <div class="result"><a class="result__a" href="https://www.example.com/page?utm_source=x">Первый</a></div>
            <div class="result"><a class="result__a" href="https://example.com/page">Дубль</a></div>
            <div class="result"><a class="result__a" href="https://example.com/page?id=2">Другой</a></div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 2)
        #expect(hits.first?.title == "Первый")
        #expect(hits.last?.title == "Другой")
    }

    @Test func resultsAreLimitedPerDomain() {
        let example = (1...5).map {
            #"<div class="result"><a class="result__a" href="https://example.com/\#($0)">E\#($0)</a></div>"#
        }.joined()
        let other = (1...2).map {
            #"<div class="result"><a class="result__a" href="https://other.com/\#($0)">O\#($0)</a></div>"#
        }.joined()
        let hits = WebSearchTool.parseResults(example + other)
        #expect(hits.count == 4)
        #expect(hits.filter { $0.domain == "example.com" }.count == 2)
        #expect(hits.filter { $0.domain == "other.com" }.count == 2)
    }

    @Test func hitsAreCappedAtFour() {
        let html = (1...6).map {
            #"<div class="result"><a class="result__a" href="https://site\#($0).com/">S\#($0)</a></div>"#
        }.joined()
        #expect(WebSearchTool.parseResults(html).count == 4)
    }

    @Test func privateAndSearchEngineLinksAreDropped() {
        let html = """
            <div class="result"><a class="result__a" href="http://127.0.0.1/">Локальный</a></div>
            <div class="result"><a class="result__a" href="https://duckduckgo.com/y.js?ad_domain=x">Служебный</a></div>
            <div class="result"><a class="result__a" href="https://example.com/ok">Нормальный</a></div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.title == "Нормальный")
    }

    @Test func challengePageDoesNotFallBackToNavigationLinks() {
        let html = """
            <div class="anomaly-modal">bots use DuckDuckGo too</div>
            <a href="https://example.com/nav">Навигация</a>
            """
        #expect(WebSearchTool.parseResults(html).isEmpty)
    }

    @Test func noResultsPageIsNotTreatedAsResults() {
        let html = """
            <div class="no-results">Ничего не найдено</div>
            <a href="https://example.com/nav">Навигация</a>
            """
        #expect(WebSearchTool.parseResults(html).isEmpty)
    }

    @Test func missingSnippetIsAllowed() {
        let html = """
            <div class="result"><a class="result__a" href="https://example.com/a">Только заголовок</a></div>
            """
        let hits = WebSearchTool.parseResults(html)
        #expect(hits.count == 1)
        #expect(hits.first?.snippet == "")
    }

    @Test func searXNGJSONIsParsed() throws {
        let json = """
            {
              "results": [
                {"title": "Первый", "url": "https://example.com/a", "content": "Описание",
                 "publishedDate": "2026-11-05T09:30:00"},
                {"title": "Локальный", "url": "http://127.0.0.1/", "content": "Нет"},
                {"title": "Второй", "url": "https://example.org/b", "content": null}
              ]
            }
            """
        let hits = try WebSearchTool.parseSearXNG(Data(json.utf8))
        #expect(hits.count == 2)
        #expect(hits.first?.snippet == "Описание")
        #expect(hits.last?.snippet == "")
        #expect(hits.map(\.published) == ["2026-11-05", nil])
    }

    @Test func duckDuckGoURLIncludesFreshnessSafeSearchAndRegion() throws {
        let url = try #require(
            WebSearchTool.makeDuckDuckGoURL(
                query: "новости",
                freshness: .week,
                safeSearch: true
            )
        )
        let items = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        )
        #expect(items.first { $0.name == "df" }?.value == "w")
        #expect(items.first { $0.name == "kp" }?.value == "1")
        #expect(items.first { $0.name == "kl" }?.value == "ru-ru")
    }

    @Test func searXNGURLUsesJSONAndMapsWeekToMonth() throws {
        let base = try #require(URL(string: "https://searx.example.org"))
        let url = try #require(
            WebSearchTool.makeSearXNGURL(
                base: base,
                query: "новости",
                freshness: .week,
                safeSearch: false
            )
        )
        #expect(url.path == "/search")
        let items = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        )
        #expect(items.first { $0.name == "format" }?.value == "json")
        #expect(items.first { $0.name == "language" }?.value == "ru")
        #expect(items.first { $0.name == "safesearch" }?.value == "0")
        #expect(items.first { $0.name == "time_range" }?.value == "month")
    }

    @Test func malformedSearXNGResponseThrows() {
        do {
            _ = try WebSearchTool.parseSearXNG(Data("not json".utf8))
            Issue.record("Expected invalid response")
        } catch is WebSearchTool.SearchFailure {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
