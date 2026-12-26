import Testing

@testable import LamoMLX

/// Real pages in a real web view, without a window.
@Suite(.timeLimit(.minutes(1)))
struct MiniAppWebPageTests {
    @Test func aPageCanKeepValuesWhileItIsOpen() async {
        let probe = MiniAppPageProbe()
        defer { probe.close() }
        await probe.open(
            project([
                ("index.html", "<body><p id=\"out\"></p><script src=\"app.js\"></script></body>"),
                (
                    "app.js",
                    """
                    localStorage.setItem('best', 7);
                    document.getElementById('out').textContent =
                      localStorage.getItem('best') + '/' + localStorage.length + '/' + localStorage.getItem('x');
                    """
                ),
            ]).page())

        #expect(await probe.run("document.getElementById('out').textContent") == "7/1/null")
        #expect(probe.errors == [])
    }

    @Test func anErrorNamesItsFileAndTheOtherScriptsStillRun() async throws {
        let probe = MiniAppPageProbe()
        defer { probe.close() }
        await probe.open(
            project([
                (
                    "index.html",
                    "<body><script src=\"bad.js\"></script><script src=\"good.js\"></script></body>"
                ),
                ("bad.js", "\nconst a = 1;\nmissing.start();"),
                ("good.js", "window.ran = true;"),
            ]).page())

        let error = try #require(probe.errors.first)
        #expect(error.text.contains("missing"))
        #expect(error.path == "bad.js" && error.line == 3)
        #expect(await probe.run("window.ran") == "true")
    }

    // MARK: - The check after an agent turn

    @Test func aWorkingAppPassesTheCheck() async {
        let app = project([
            (
                "index.html",
                """
                <body><input id="name"><button id="add">Добавить</button><ul id="list"></ul>
                <a href="https://example.com">x</a><script src="app.js"></script></body>
                """
            ),
            (
                "app.js",
                """
                document.getElementById('add').onclick = () => {
                  const row = document.createElement('li');
                  row.textContent = document.getElementById('name').value;
                  document.getElementById('list').append(row);
                  new AudioContext().resume();
                  navigator.clipboard.writeText('x');
                };
                """
            ),
        ])
        #expect(await AgentPageCheck.problems(in: app) == [])
    }

    /// It works only until it is closed.
    @Test func dataThePageCannotReadIsFound() async throws {
        let app = project([
            (
                "index.html",
                "<body><button id=\"add\">Добавить</button><p id=\"out\"></p><script src=\"app.js\"></script></body>"
            ),
            (
                "app.js",
                """
                const items = JSON.parse(localStorage.getItem('items')) || [];
                document.getElementById('add').onclick = () => {
                  items.push({ name: 'x' });
                  localStorage.setItem('items', items);
                  document.getElementById('out').textContent = items.length;
                };
                """
            ),
        ])
        let problem = try #require(await AgentPageCheck.problems(in: app).first)
        #expect(problem.path == "app.js" && problem.line == 1)
        #expect(problem.message.contains("opened again"))
    }

    @Test func aButtonThatFailsIsFoundByPressingIt() async throws {
        let app = project([
            (
                "index.html",
                "<body><button>Старт</button><script src=\"app.js\"></script></body>"
            ),
            (
                "app.js",
                """
                const button = document.querySelector('button');
                button.onclick = () => {
                  document.querySelector('.score').textContent = 1;
                };
                """
            ),
        ])
        let problems = await AgentPageCheck.problems(in: app)
        let problem = try #require(problems.first)
        #expect(problems.count == 1)
        #expect(problem.path == "app.js" && problem.line == 3)
        #expect(problem.message.contains("after \"Старт\" is pressed"))
    }

    @Test func aScriptInsideThePageIsNamedByItsLine() async throws {
        let app = project([
            ("index.html", "<html>\n<head></head>\n<body>\n<script>\nstartGame();\n</script>\n</body></html>")
        ])
        let problem = try #require(await AgentPageCheck.problems(in: app).first)
        #expect(problem.path == "index.html" && problem.line == 5)
    }

    @Test func aButtonNobodyListensToIsReported() async throws {
        let app = project([
            (
                "index.html",
                """
                <body><p id="n">0</p><button id="plus">+1</button><button id="minus">−1</button>
                <script src="app.js"></script></body>
                """
            ),
            (
                "app.js",
                """
                const n = document.getElementById('n');
                document.getElementById('plus').addEventListener('click', () => {
                  n.textContent = Number(n.textContent) + 1;
                });
                """
            ),
        ])
        let problems = await AgentPageCheck.problems(in: app)
        let problem = try #require(problems.first)
        #expect(problems.count == 1)
        #expect(problem.message.contains("\"−1\" does nothing"))
        #expect(!problem.isBlocking)
    }

    @Test func aHandlerThatChangesNothingIsReported() async throws {
        let app = project([
            (
                "index.html",
                "<body><p id=\"n\">0</p><button>+1</button><script src=\"app.js\"></script></body>"
            ),
            (
                "app.js",
                """
                const n = document.getElementById('n');
                document.querySelector('button').onclick = () => { n.value = 1; };
                """
            ),
        ])
        let problem = try #require(await AgentPageCheck.problems(in: app).first)
        #expect(problem.path == "app.js" && !problem.isBlocking)
        #expect(problem.message.contains("nothing on the page changes"))
    }

    /// Nobody has typed anything yet, and zero is divided by zero.
    @Test(arguments: [("0", true), ("60", false)])
    func anAppThatOpensWithNaNIsReported(speed: String, isReported: Bool) async throws {
        let app = MiniAppProject(files: [
            MiniAppFile(
                path: "index.html",
                content: """
                    <body><input id="speed" type="number" value="\(speed)" oninput="render()"><p id="out"></p>
                    <script>
                    function render() { out.textContent = 0 / Number(document.getElementById('speed').value); }
                    render();
                    </script></body>
                    """)!
        ])
        let problems = await AgentPageCheck.problems(in: app)
        #expect(problems.contains { $0.message.contains("shows NaN as soon as it opens") } == isReported)
        #expect(problems.isEmpty != isReported)
    }

    @Test func aWrongNumberOnThePageIsReported() async throws {
        let app = project([
            (
                "index.html",
                """
                <body><input id="bill" value="200"><button id="tip">15%</button><p id="out"></p>
                <script src="app.js"></script></body>
                """
            ),
            (
                "app.js",
                "document.getElementById('tip').onclick = () => { out.textContent = bill * 0.15; };"
            ),
        ])
        let problems = await AgentPageCheck.problems(in: app)
        #expect(problems.count == 1)
        #expect(problems.first?.message.contains("after \"15%\" is pressed, the page shows NaN") == true)
    }

    /// «Make a dark theme», and the text stays black.
    @Test(arguments: [("#000", true), ("#fff", false), ("transparent", false)])
    func textInTheColorOfThePageIsReported(color: String, isUnseen: Bool) async {
        let app = project([
            (
                "index.html",
                """
                <style>body { background: #000; color: \(color); }</style>
                <body><h1>Дела</h1></body>
                """
            )
        ])
        let problems = await AgentPageCheck.problems(in: app)
        #expect(problems.isEmpty == !isUnseen)
        if isUnseen { #expect(problems.first?.message.contains("<h1> (Дела) cannot be seen") == true) }
    }

    /// Both handlers call render(), and neither says which button it was.
    @Test(arguments: [("render()", true), ("percent = Number(this.textContent); render()", false)])
    func numbersThatChangeNothingAreReported(handler: String, isBroken: Bool) async {
        let app = project([
            (
                "index.html",
                """
                <body><button onclick="\(handler)">15</button><button onclick="\(handler)">20</button>
                <p id="out"></p><script>
                let percent = 0;
                function render() { document.getElementById('out').textContent = percent * 2; }
                render();
                </script></body>
                """
            )
        ])
        let problems = await AgentPageCheck.problems(in: app)
        #expect(problems.isEmpty == !isBroken)
        if isBroken {
            #expect(problems.first?.message.contains("nothing on the page changes after \"15\", \"20\"") == true)
        }
    }

    /// The check must not blame an app for a button that is quiet for a reason.
    @Test(arguments: [
        "document.body.addEventListener('click', (e) => { if (e.target.id == 'a') out.textContent += 1; });",
        "a.onclick = () => { setTimeout(() => { out.textContent = 1; }, 5000); };",
        "a.onclick = () => localStorage.setItem('a', 1);",
        "a.onclick = () => { alert('x'); };",
        "a.onclick = () => { document.querySelector('canvas').getContext('2d').fillRect(0, 0, 5, 5); };",
        "a.onclick = () => location.reload();",
        "a.onclick = () => { field.value = 'x'; };",
        "a.type = 'submit'; document.querySelector('form').onsubmit = (e) => { e.preventDefault(); out.textContent = 1; };",
    ])
    func quietButtonsAreNotBlamed(script: String) async {
        let app = project([
            (
                "index.html",
                """
                <body><p id="out"></p><canvas></canvas>
                <form><input id="field"><button id="a" type="button">x</button></form>
                <script src="app.js"></script></body>
                """
            ),
            (
                "app.js",
                """
                const a = document.getElementById('a'), out = document.getElementById('out');
                const field = document.getElementById('field');
                \(script)
                """
            ),
        ])
        #expect(await AgentPageCheck.problems(in: app) == [])
    }

    @Test func anEndlessScriptDoesNotHoldTheTurn() async {
        let app = project([
            ("index.html", "<body><button onclick=\"while (true) {}\">x</button></body>")
        ])
        let start = ContinuousClock.now
        #expect(await AgentPageCheck.problems(in: app, timeout: .seconds(1)) == [])
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    private func project(_ files: [(String, String)]) -> MiniAppProject {
        MiniAppProject(files: files.compactMap { MiniAppFile(path: $0.0, content: $0.1) })
    }
}
