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
}
