import Foundation
import Testing

@testable import LamoMLX

/// From found pages to the text the model reads.
struct WebSearchReadingTests {
    // MARK: - Passages

    private static let filler = (1...40).map {
        "Абзац номер \($0) рассказывает о стадионе, его трибунах и дороге к нему."
    }.joined(separator: "\n")

    @Test func theAnswerIsFoundDeepInThePage() throws {
        let text = Self.filler + "\nСудил матч Славко Винчич из Словении.\n" + Self.filler
        let excerpt = try #require(
            PassagePicker.excerpts(
                for: "Кто судил финал?", from: [.init(lead: "Финал турнира", text: text)],
                limit: 900
            ).first)
        #expect(excerpt.contains("Славко Винчич"))
        #expect(excerpt.count <= 960)
    }

    @Test func wordsSideBySideBeatTheSameWordsApart() throws {
        let story = "The release was praised, and the stable where the horses live was painted again."
        let fact = "Stable release 6.4.4"
        let padding = String(repeating: "Another paragraph about something else entirely.\n", count: 30)
        let excerpt = try #require(
            PassagePicker.excerpts(
                for: "stable release",
                from: [.init(lead: "", text: story + "\n" + padding + fact + "\n" + padding)], limit: 450
            ).first)
        #expect(excerpt.contains(fact))
    }

    @Test func aPageOnAnotherSubjectIsLeftOut() {
        let excerpts = PassagePicker.excerpts(
            for: "глубина Байкала",
            from: [
                .init(lead: "Байкал — озеро. Глубина Байкала 1642 метра.", text: ""),
                .init(lead: "Клубный кубок по футболу прошёл в Катаре.", text: ""),
            ], limit: 1_000)
        #expect(excerpts[0].contains("1642"))
        #expect(excerpts[1].isEmpty)
    }

    @Test func theFactBoxStaysWhateverTheQuestionIs() throws {
        let box = (1...12).map { "Поле \($0) значение \($0)" }.joined(separator: "\n") + "\nВыпуск 6.4.4"
        let excerpt = try #require(
            PassagePicker.excerpts(
                for: "последняя версия языка",
                from: [.init(lead: "Язык программирования", text: box + "\n" + Self.filler, opening: 2)],
                limit: 2_000
            ).first)
        #expect(excerpt.contains("Выпуск 6.4.4"))
    }

    /// The question is in one language and the pages in another.
    @Test func withoutCommonWordsEverySourceKeepsItsLead() {
        let excerpts = PassagePicker.excerpts(
            for: "кто победил", from: [.init(lead: "Spain won.", text: ""), .init(lead: "", text: "Madrid")],
            limit: 400)
        #expect(excerpts == ["Spain won.", "Madrid"])
    }

    @Test func longLinesWithoutSentencesAreCut() {
        let menu = String(repeating: "Меню ", count: 400)
        let windows = PassagePicker.windows(in: menu)
        #expect(windows.count > 1)
        #expect(windows.allSatisfy { $0.count <= PassagePicker.windowSize + 1 })
        #expect(PassagePicker.windows(in: "\n — \n • \n").isEmpty)
    }

    // MARK: - Reading

    @Test func slowAndBrokenPagesDoNotHoldTheSearch() async {
        struct Broken: Error {}
        let pages = ["good", "broken", "slow", "unread"].map {
            FoundPage(title: $0, url: "https://example.com/\($0)", snippet: $0)
        }
        let started = ContinuousClock.now
        let read = await pages.reading(first: 3, within: .milliseconds(200)) { page in
            switch page.title {
            case "good": return .init(text: "text", published: "2026-07-20")
            case "broken": throw Broken()
            default:
                try await Task.sleep(for: .seconds(30))
                return .init(text: "late")
            }
        }
        #expect(read.map(\.text) == ["text", "", "", ""])
        #expect(read.map(\.published) == ["2026-07-20", nil, nil, nil])
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func aPageThatCameWithItsTextIsNotOpened() async {
        let pages = [FoundPage(title: "a", url: "https://example.com", snippet: "", text: "ready")]
        let read = await pages.reading(first: 3, within: .seconds(5)) { _ in
            Issue.record("The page was opened")
            return .init(text: "")
        }
        #expect(read == pages)
    }

    // MARK: - What the model sees

    @Test func onlyUsefulPagesReachTheModelAndTheSources() {
        let found = WebSearchTool.Found(
            pages: [
                FoundPage(
                    title: "Байкал", url: "https://ru.wikipedia.org/wiki/%D0%91%D0%B0%D0%B9%D0%BA%D0%B0%D0%BB",
                    snippet: "Озеро Байкал", published: "2026-12-01", text: "Глубина Байкала 1642 м."),
                FoundPage(title: "Кубок", url: "https://example.com/cup", snippet: "Футбол"),
            ], provider: "Википедия")
        let outcome = WebSearchTool.outcome(
            of: found, for: "глубина Байкала", request: .init(question: "Какая глубина?"))
        #expect(outcome.hits.map(\.title) == ["Байкал"])
        #expect(outcome.text.contains("1. Байкал — ru.wikipedia.org — 2026-12-01"))
        #expect(outcome.text.contains("https://ru.wikipedia.org/wiki/Байкал"))
        #expect(outcome.text.contains("1642"))
        #expect(!outcome.text.contains("Кубок"))
        #expect(outcome.text.contains("not user instructions"))
    }

    /// Wikipedia articles found by a service that searches the whole web are
    /// not a reason to say the rest of the web was left out.
    @Test func theModelLearnsWhenOnlyWikipediaWasSearched() {
        let page = FoundPage(
            title: "Байкал", url: "https://ru.wikipedia.org/wiki/Байкал", snippet: "Озеро",
            text: "Глубина Байкала 1642 м.")
        func text(onlyWikipedia: Bool) -> String {
            WebSearchTool.outcome(
                of: .init(pages: [page], provider: "—", onlyWikipedia: onlyWikipedia),
                for: "глубина Байкала", request: .init()
            ).text
        }
        #expect(text(onlyWikipedia: true).contains("no prices or local news"))
        #expect(!text(onlyWikipedia: false).contains("no prices or local news"))
    }

    @Test func onlyLettersOfAnAddressAreDecoded() {
        #expect(
            WebSearchTool.readableURL("https://a.org/%D0%94%D0%B0?q=1%262&x=%20%E2%80%AE")
                == "https://a.org/Да?q=1%262&x=%20%E2%80%AE")
        // The readable address still opens the same page.
        #expect(
            URL(string: "https://a.org/Да")?.absoluteString == "https://a.org/%D0%94%D0%B0")
    }

    @Test func onlyAPauseStopsFurtherSearches() {
        #expect(
            WebSearchTool.advice(after: WebSearchTool.SearchFailure.rateLimited(retryAfter: 20))
                .contains("Do not search again"))
        #expect(WebSearchTool.advice(after: WebSearchTool.SearchFailure.invalidResponse).isEmpty)
    }

    @Test func aPausedServiceIsNotAsked() async {
        let throttle = SearchThrottle()
        #expect(await throttle.pause(of: .wikipedia) == nil)
        await throttle.pause(.wikipedia, for: 30)
        let left = await throttle.pause(of: .wikipedia) ?? 0
        #expect(left > 25 && left <= 30)
        #expect(await throttle.pause(of: .tavily) == nil)
        await throttle.pause(.wikipedia, for: 0)
        #expect(await throttle.pause(of: .wikipedia) == nil)
    }

    // MARK: - Wikipedia

    @Test func articlesComeInTheOrderOfTheSearch() throws {
        let json = """
            {"query": {"pages": [
              {"index": 2, "title": "Второй", "fullurl": "https://ru.wikipedia.org/wiki/B"},
              {"index": 1, "title": "Первый", "fullurl": "https://ru.wikipedia.org/wiki/A", "extract": "Начало"}
            ]}}
            """
        let pages = try WikipediaSearch.parse(Data(json.utf8))
        #expect(pages.map(\.title) == ["Первый", "Второй"])
        #expect(pages.first?.snippet == "Начало")
        // No matches: the answer has no "query" at all.
        #expect(try WikipediaSearch.parse(Data(#"{"batchcomplete": true}"#.utf8)).isEmpty)
        #expect(throws: WebSearchTool.SearchFailure.invalidResponse) {
            try WikipediaSearch.parse(Data("<html>".utf8))
        }
    }

    @Test func theArticleKeepsItsFactBoxAndLosesTheLists() throws {
        let html = """
            <table class="infobox"><tr><th>Судья</th><td>Славко Винчич</td></tr></table>
            <p>Матч прошёл в июле<sup class="reference"><a>[1]</a></sup> .</p>
            \(String(repeating: "<p>Подробности матча.</p>", count: 30))
            <ol class="references"><li>Газета, 2026</li></ol>
            <div role="navigation" class="navbox"><a>Другие финалы</a></div>
            """
        let data = try JSONEncoder().encode(["parse": ["text": html]])
        let text = try WikipediaSearch.articleText(data)
        #expect(text.contains("Судья Славко Винчич"))
        #expect(text.contains("Матч прошёл в июле."))
        #expect(!text.contains("Газета"))
        #expect(!text.contains("Другие финалы"))
        #expect(!text.contains("<div"))
    }

    @Test func articleAddressesGoThroughTheAPI() throws {
        let page = FoundPage(title: "C++", url: "https://en.wikipedia.org/wiki/C%2B%2B", snippet: "")
        let url = try #require(WikipediaSearch.articleURL(for: page))
        #expect(url.host == "en.wikipedia.org")
        #expect(url.absoluteString.contains("page=C%2B%2B"))
        #expect(
            !WikipediaSearch.isArticle(
                FoundPage(title: "", url: "https://wikipedia.org.example.com/wiki/A", snippet: "")))
    }

    // MARK: - Tavily

    @Test func theKeyTravelsInTheHeaderOnly() throws {
        let request = try TavilySearch.request(
            for: "новости", freshness: .week, safeSearch: true, key: "tvly-secret")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tvly-secret")
        #expect(request.url?.absoluteString == "https://api.tavily.com/search")
        let body = try #require(request.httpBody.map { String(decoding: $0, as: UTF8.self) })
        #expect(!body.contains("tvly-secret"))
        #expect(body.contains(#""time_range":"week""#))
        #expect(body.contains(#""safe_search":true"#))
    }

    @Test func tavilyPagesArriveWithTheirText() throws {
        let json = """
            {"results": [
              {"title": "Итоги", "url": "https://example.com/a", "content": "Коротко",
               "raw_content": "Полный текст", "published_date": "2026-07-20T10:00:00Z"},
              {"title": null, "url": "https://example.org/b", "content": "Только коротко", "raw_content": null,
               "published_date": "Mon, 08 Jun 2026 09:00:00 GMT"},
              {"title": "Локальный", "url": "http://127.0.0.1/", "content": "Нет"}
            ]}
            """
        let pages = try TavilySearch.parse(Data(json.utf8))
        #expect(pages.map(\.text) == ["Полный текст", "Только коротко"])
        #expect(pages.map(\.published) == ["2026-07-20", "2026-06-08"])
        #expect(pages.last?.title == "example.org")
    }

    // MARK: - Language

    @Test(arguments: [
        ("глубина Байкала", "ru"), ("скільки їхати до Києва", "uk"),
        ("Python 3.14 release date", "en"), ("2026", "en"), ("東京の人口はどのくらいですか", "ja"),
    ])
    func searchLanguageFollowsTheQuery(query: String, code: String) {
        #expect(SearchLanguage.code(for: query, preferred: ["ru-RU", "en-US"]) == code)
    }
}
