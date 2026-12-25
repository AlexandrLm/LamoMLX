import Foundation
import Testing

@testable import LamoMLX

struct WebTextTests {
    @Test func titleAndEntitiesAreDecoded() {
        let html = """
            <html><head><title>Привет &amp; мир</title><style>.x{}</style></head>
            <body><p>Первый абзац</p></body></html>
            """
        #expect(WebText.title(from: html) == "Привет & мир")
        #expect(WebText.clean(html).contains("Первый абзац"))
    }

    @Test func scriptsAndStylesAreRemoved() {
        let html = "<body><p>Текст</p><script>bad()</script><style>.x{color:red}</style></body>"
        let clean = WebText.clean(html)
        #expect(clean.contains("Текст"))
        #expect(!clean.contains("bad()"))
        #expect(!clean.contains("color:red"))
    }

    @Test func numericEntitiesAreDecoded() {
        #expect(WebText.clean("<p>&#1055;&#x440;&#1080;вет</p>") == "Привет")
    }

    @Test func readableTextPrefersMainAndDropsBoilerplate() {
        let longBody = String(repeating: "Полезный текст. ", count: 30)
        let html = """
            <body>
            <nav>Меню</nav>
            <main><p>\(longBody)</p></main>
            <footer>Подвал</footer>
            </body>
            """
        let text = WebText.readableText(from: html)
        #expect(text.contains("Полезный текст"))
        #expect(!text.contains("Меню"))
        #expect(!text.contains("Подвал"))
    }

    @Test func httpCharsetIsUsed() throws {
        let body = "<p>Привет</p>"
        let data = try #require(body.data(using: .windowsCP1251))
        let response = try #require(
            HTTPURLResponse(
                url: URL(string: "https://example.com")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/html; charset=windows-1251"]
            )
        )

        let decoded = WebText.decode(data, response: response)
        #expect(decoded?.contains("Привет") == true)
        #expect(WebText.isSupportedContentType(response))
        #expect(WebText.isHTML(response))
    }

    @Test func metaCharsetIsUsedWithoutResponse() throws {
        let html = """
            <html><head><meta charset="windows-1251"></head>
            <body>Привет</body></html>
            """
        let data = try #require(html.data(using: .windowsCP1251))

        let decoded = WebText.decode(data, response: nil)
        #expect(decoded?.contains("Привет") == true)
    }

    @Test func binaryContentTypeIsRejected() throws {
        let response = try #require(
            HTTPURLResponse(
                url: URL(string: "https://example.com/file.pdf")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/pdf"]
            )
        )

        #expect(!WebText.isSupportedContentType(response))
        #expect(WebText.decode(Data([0, 1, 2, 3]), response: response) == nil)
    }

    @Test func plainTextIsReadWithoutHTMLExtraction() throws {
        let response = try #require(
            HTTPURLResponse(
                url: URL(string: "https://example.com/notes.txt")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/plain; charset=utf-8"]
            )
        )

        #expect(WebText.isSupportedContentType(response))
        #expect(!WebText.isHTML(response))
        #expect(WebText.decode(Data("Привет".utf8), response: response) == "Привет")
    }

    @Test func attributesAreParsedRegardlessOfOrderAndQuotes() {
        let attributes = #" href='https://example.com/a' class="result__a extra" data-x="1""#
        #expect(WebText.attribute("class", in: attributes) == "result__a extra")
        #expect(WebText.attribute("href", in: attributes) == "https://example.com/a")
        #expect(WebText.attribute("missing", in: attributes) == nil)
    }

    @Test(arguments: [
        ("2026-11-05T09:30:00+03:00", "2026-11-05"), (" 2026-11-05 ", "2026-11-05"),
        ("Mon, 08 Jun 2026 09:00:00 GMT", "2026-06-08"), ("5 November 2026", "2026-11-05"),
        ("вчера", "вчера"),
    ])
    func datesBecomeComparable(raw: String, day: String) {
        #expect(WebText.day(from: raw) == day)
    }

    @Test func anEmptyDateIsNoDate() {
        #expect(WebText.day(from: "  ") == nil)
    }
}
