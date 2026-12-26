import Foundation
import Observation
import Testing
import WebKit

@testable import LamoMLX

/// The page and the app around it, in a real web view.
@Suite(.timeLimit(.minutes(1)))
struct MiniAppSessionTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "mini-apps-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func whatAPageKeepsIsThereNextTime() async throws {
        let library = MiniAppLibrary(
            store: MiniAppStore(directory: directory), defaults: .scratch())
        let project = project(
            """
            <body><p id="out"></p><script>
              const before = localStorage.getItem('n');
              localStorage.setItem('n', Number(before) + 1);
              localStorage.best = 'я';
              localStorage.setItem('gone', '1');
              localStorage.removeItem('gone');
              document.getElementById('out').textContent = before + '/' + localStorage.length;
            </script></body>
            """)
        library.update(project, chat: UUID())
        let id = try #require(library.apps.first?.id)

        #expect(await opened(project.page(), app: id, library: library) == "null/2")
        #expect(library.values(of: id) == ["n": "1", "best": "я"])
        // As after a restart of the phone.
        library.flush()
        let later = MiniAppLibrary(store: MiniAppStore(directory: directory), defaults: .scratch())
        #expect(await opened(project.page(), app: id, library: later) == "1/2")
        #expect(later.values(of: id)["n"] == "2")
        later.flush()
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func aPageForTheKeyboardGetsKeys() async {
        let page = project(
            """
            <body><p id="out">0</p><script>
              let x = 0;
              document.addEventListener('keydown', (event) => {
                if (event.key === 'ArrowLeft') x -= 1;
                if (event.keyCode === 39) x += 1;
                document.getElementById('out').textContent = x;
              });
            </script></body>
            """
        ).page()
        let session = MiniAppSession()
        let webView = session.makeWebView()
        session.show(page)
        await wait { session.keys == [.left, .right] }
        for key in [MiniAppKey.right, .right, .left] { session.press(key, isDown: true) }
        #expect(await text(of: webView) == "1")
        session.close()
    }

    @Test func aPageWithItsOwnArrowsGetsNone() async throws {
        let page = try #require(AgentRecipe.arcade.page(inRussian: true))
        let probe = MiniAppPageProbe()
        await probe.open(project(page).page())
        // The keys are looked for right after loading.
        _ = await probe.run("new Promise(done => setTimeout(done, 50))")
        try await Task.sleep(for: .milliseconds(100))
        #expect(probe.keys == [])
        probe.close()
    }

    // MARK: - The look

    @Test func aPlainPageGetsTheDesignOfTheApp() {
        let page = project("<body><h1>Привет</h1></body>").page()
        #expect(MiniAppKit.fillsScreen(page) && MiniAppKit.followsSystem(page))
    }

    @Test func aFewColorsKeepTheDesignInItsLightVersion() {
        let page = project(
            "<head><style>.cell { background: #fff; }</style></head><body><p>x</p></body>").page()
        #expect(MiniAppKit.fillsScreen(page) && !MiniAppKit.followsSystem(page))
        let variables = project(
            "<head><style>:root { --bg: #ffe; --accent: #e91e63; }</style></head><body></body>").page()
        #expect(MiniAppKit.followsSystem(variables))
    }

    @Test func aPageWithADesignIsLeftAlone() {
        let page = MiniAppProject(files: [
            MiniAppFile(path: "index.html", content: "<body><h1>x</h1></body>")!,
            MiniAppFile(path: "styles.css", content: "body { margin: 0; background: #fafafa; }")!,
        ]).page()
        #expect(!MiniAppKit.fillsScreen(page))
        #expect(page.contains("tap-highlight-color"))
    }

    @Test func thePageHasOneViewport() {
        let page = project(
            "<html><head><meta name=\"viewport\" content=\"width=600\"></head><body></body></html>"
        ).page()
        #expect(page.ranges(of: "name=\"viewport\"").count == 1 && !page.contains("width=600\""))
    }

    // MARK: - Handlers

    /// `remove` inside `onclick` is a method of the button itself.
    @Test func aHandlerCallsTheFunctionOfThePage() async {
        let probe = MiniAppPageProbe()
        await probe.open(
            project(
                """
                <body><ul id="list"></ul><script>
                  let items = ['a', 'b'];
                  function remove(i) { items.splice(i, 1); render(); }
                  function render() {
                    document.getElementById('list').innerHTML =
                      items.map((item, i) => `<li>${item}<button onclick="remove(${i})">x</button></li>`).join('');
                  }
                  render();
                </script></body>
                """
            ).page())
        _ = await probe.run("document.querySelector('button').click()")
        #expect(await probe.run("document.querySelectorAll('li').length") == "1")
        probe.close()
    }

    @Test func aCallThroughAnObjectStaysAsItIs() {
        let source = "<button onclick=\"this.remove()\">x</button><script>function remove() {}</script>"
        #expect(MiniAppInlineHandlers.fixing([source]) == [source])
    }

    // MARK: - Helpers

    private func project(_ html: String) -> MiniAppProject {
        MiniAppProject(files: [MiniAppFile(path: "index.html", content: html)!])
    }

    private func opened(_ page: String, app: UUID, library: MiniAppLibrary) async -> String? {
        let session = MiniAppSession(app: app, library: library)
        let webView = session.makeWebView()
        session.show(page)
        await wait { !session.isLoading }
        let text = await text(of: webView)
        session.close()
        return text
    }

    private func text(of webView: WKWebView) async -> String? {
        try? await webView.evaluateJavaScript("document.getElementById('out').textContent") as? String
    }

    private func wait(until isDone: @escaping () -> Bool) async {
        while !isDone() {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = isDone() } onChange: { continuation.resume() }
            }
            await Task.yield()
        }
    }
}
