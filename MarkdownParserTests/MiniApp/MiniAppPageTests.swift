import Foundation
import Testing

@testable import LamoMLX

struct MiniAppPageTests {
    @Test func scriptsRunInTheOrderOfThePage() throws {
        let page = page([
            ("index.html", """
                <html><body><main></main>
                <script src="z-data.js"></script>
                <script>start(items)</script>
                <script src="app.js"></script></body></html>
                """),
            ("app.js", "APP()"), ("z-data.js", "const items = []"), ("extra.js", "EXTRA()"),
        ])
        try expectOrder(["const items = []", "start(items)", "APP()", "EXTRA()"], in: page)
        #expect(!page.contains("src=\"app.js\""))
        #expect(page.contains("<script data-lamo-file=\"app.js\">"))
    }

    @Test func aScriptInTheHeadWaitsForThePage() throws {
        let page = page([
            ("index.html", "<html><head><script src='app.js'></script></head><body><p id=a></p></body></html>"),
            ("app.js", "APP()"),
        ])
        try expectOrder(["<p id=a>", "APP()"], in: page)
    }

    @Test func aScriptInTheHeadStaysThereForInlineCode() throws {
        let page = page([
            ("index.html", """
                <html><head><script src="lib.js"></script><script defer src="app.js"></script></head>
                <body><script>useLib()</script></body></html>
                """),
            ("app.js", "APP()"), ("lib.js", "LIB()"),
        ])
        try expectOrder(["LIB()", "useLib()", "APP()"], in: page)
    }

    @Test func stylesFollowTheirLinks() throws {
        let page = page([
            ("index.html", """
                <html><head><link rel="stylesheet" href="z.css"><link rel="stylesheet" href="a.css"></head>
                <body></body></html>
                """),
            ("a.css", "A {}"), ("z.css", "Z {}"),
        ])
        try expectOrder(["Z {}", "A {}"], in: page)
    }

    @Test func aCommentedScriptIsNotLostAndPicturesAreEmbedded() {
        let page = page([
            ("index.html", "<!-- <script src=\"app.js\"></script> --><img src=\"icons/a.svg\">"),
            ("app.js", "APP()"), ("icons/a.svg", "<svg/>"),
        ])
        #expect(page.contains("<!-- <script src=\"app.js\"></script> -->"))
        #expect(page.contains("APP()"))
        #expect(page.contains("src=\"data:image/svg+xml;base64,PHN2Zy8+\""))
    }

    @Test func theAppIsCalledByItsTitle() {
        #expect(project([("index.html", "<title> Таймер </title>")]).title == "Таймер")
        #expect(project([("index.html", "<h1>Вода</h1>")]).title == "Вода")
        #expect(project([("index.html", "<title>Document</title><h1>Вода</h1>")]).title == "Вода")
        #expect(project([("index.html", "<h1>${name}</h1><p>x</p>")]).title == nil)
    }

    private func project(_ files: [(String, String)]) -> MiniAppProject {
        MiniAppProject(files: files.compactMap { MiniAppFile(path: $0.0, content: $0.1) })
    }

    private func page(_ files: [(String, String)]) -> String { project(files).page() }

    private func expectOrder(_ parts: [String], in page: String) throws {
        let positions = try parts.map { try #require(page.range(of: $0), "\($0)").lowerBound }
        #expect(positions == positions.sorted(), "\(page)")
    }
}
