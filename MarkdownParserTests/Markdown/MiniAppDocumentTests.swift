import Testing

@testable import LamoMLX

struct MiniAppDocumentTests {
    @Test func fullDocumentGetsSandboxMetadataBeforeContent() throws {
        let source = """
            <!doctype html>
            <html><head><title>Counter</title></head><body><button>+1</button></body></html>
            """
        let page = MiniAppDocument.page(from: source)

        #expect(page.contains("<title>Counter</title>"))
        #expect(page.contains("Content-Security-Policy"))
        #expect(page.contains("connect-src 'none'"))
        #expect(page.contains("viewport-fit=cover"))

        let policy = try #require(page.range(of: "Content-Security-Policy"))
        let title = try #require(page.range(of: "<title>"))
        #expect(policy.lowerBound < title.lowerBound)
    }

    @Test func fragmentIsWrappedIntoAnOfflineDocument() {
        let page = MiniAppDocument.page(from: "<main><h1>7 × 8</h1></main>")

        #expect(page.lowercased().hasPrefix("<!doctype html>"))
        #expect(page.contains("<main><h1>7 × 8</h1></main>"))
        #expect(page.contains("Content-Security-Policy"))
        #expect(page.contains("font-family"))
    }

    @Test func documentsWithoutHeadStillGetSandboxMetadata() {
        let page = MiniAppDocument.page(from: "<html><body>Привет</body></html>")

        #expect(page.contains("<head>"))
        #expect(page.contains("Content-Security-Policy"))
        #expect(page.contains("Привет"))
    }

    @Test func headerFragmentIsNotMistakenForHeadTag() {
        let page = MiniAppDocument.page(from: "<header>Меню</header><button>ОК</button>")

        #expect(page.lowercased().hasPrefix("<!doctype html>"))
        #expect(page.contains("<header>Меню</header>"))
    }

    @Test func fullDocumentGetsSeparateStylesAndScripts() throws {
        let page = MiniAppDocument.page(
            from: "<html><head><title>App</title></head><body><main>Hi</main></body></html>",
            styles: ["main { color: red; }"],
            scripts: ["console.log('ok')"])

        let style = try #require(page.range(of: "main { color: red; }"))
        let headClose = try #require(page.range(of: "</head>"))
        #expect(style.lowerBound < headClose.lowerBound)

        let script = try #require(page.range(of: "console.log('ok')"))
        let bodyClose = try #require(page.range(of: "</body>"))
        #expect(script.lowerBound < bodyClose.lowerBound)
        #expect(page.contains("<title>App</title>"))
    }

    @Test func separateScriptCannotCloseItsTag() {
        let page = MiniAppDocument.page(
            from: "<div></div>",
            scripts: ["const marker = '</script><h1>oops</h1>';"])

        #expect(!page.contains("</script><h1>oops</h1>"))
        #expect(page.contains("<\\/script><h1>oops</h1>"))
    }

    @Test func onlyCompleteHTMLFencesAreRunnable() {
        #expect(MiniAppDocument.isRunnable(language: "html", code: "<div></div>"))
        #expect(MiniAppDocument.isRunnable(language: "HTML5", code: "<div></div>"))
        #expect(
            MiniAppDocument.isRunnable(
                language: nil,
                code: "<!doctype html><html></html>"))
        #expect(!MiniAppDocument.isRunnable(language: "swift", code: "print(1)"))
        #expect(!MiniAppDocument.isRunnable(language: "html", code: " \n "))
        #expect(!MiniAppDocument.isRunnable(language: nil, code: "<div></div>"))
    }
}
