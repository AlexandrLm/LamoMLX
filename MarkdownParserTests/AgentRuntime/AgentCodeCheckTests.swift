import Testing

@testable import LamoMLX

struct AgentCodeCheckTests {
    @Test func aWorkingProjectHasNoProblems() {
        let files = [
            "index.html": """
                <!doctype html>
                <html><head><title>Counter</title>
                <link rel="stylesheet" href="styles.css"></head>
                <body><button id="add">+1</button><p id='count'>0</p>
                <!-- <script src="old.js"></script> -->
                <img src="data:image/png;base64,AA==">
                <script src="js/app.js"></script></body></html>
                """,
            "styles.css": "/* { */ body::after { content: \"}\"; }",
            "js/app.js": """
                let count = 0;
                document.getElementById('add').onclick = () => {
                  count += 1;
                  document.querySelector('#count').textContent = `${count}`;
                };
                """,
            "data.json": "{\"a\": 1}",
        ]
        #expect(AgentCodeCheck.problems(in: files) == [])
    }

    @Test func syntaxErrorsNameTheLine() {
        let script = AgentCodeCheck.syntaxProblems(
            path: "app.js", content: "let a = 1;\nlet b = ;\n")
        #expect(script.map(\.line) == [2])

        // Lines of inline code are counted from the top of the page.
        let page = AgentCodeCheck.syntaxProblems(
            path: "index.html", content: "<p>x</p>\n<script>\nlet a = 1;\nif (a {\n</script>")
        #expect(page.map(\.line) == [4])

        let styles = AgentCodeCheck.syntaxProblems(path: "a.css", content: "a { }\n}\n")
        #expect(styles.map(\.line) == [2])
        #expect(AgentCodeCheck.syntaxProblems(path: "a.css", content: "a {").count == 1)
        #expect(AgentCodeCheck.syntaxProblems(path: "a.json", content: "{a}").count == 1)
        #expect(
            AgentCodeCheck.syntaxProblems(path: "a.html", content: "<script>let a = 1").count == 1)
    }

    @Test func modulesAreExplained() {
        let problems = AgentCodeCheck.syntaxProblems(
            path: "app.js", content: "import { a } from './a.js';\nexport default a;")
        #expect(problems.count == 1)
        #expect(problems.first?.message.contains("plain scripts") == true)
        // Not a module: the words are only at the start of a name.
        #expect(
            AgentCodeCheck.syntaxProblems(path: "app.js", content: "importData();\nexported = 1;")
                == [])
    }

    @Test func filesThatCannotLoadAreReported() {
        let problems = AgentCodeCheck.problems(in: [
            "index.html": """
                <script src="https://cdn.example.com/lib.js"></script>
                <script src="missing.js"></script>
                """,
            "app.js": "fetch('/api');",
        ])
        #expect(problems.count == 3)
        #expect(problems.contains { $0.message.contains("without a network") })
        #expect(problems.contains { $0.message.contains("uses missing.js") })
        #expect(problems.contains { $0.path == "app.js" && $0.message.contains("fetch") })
    }

    @Test func aLookupOfAMissingElementIsReportedOnce() {
        let problems = AgentCodeCheck.problems(in: [
            "index.html": "<p id=\"here\"></p>",
            "app.js": """
                document.getElementById('here');
                document.getElementById('gone');
                document.querySelector('#gone');
                """,
        ])
        #expect(problems.map(\.line) == [2])
        #expect(problems.first?.message.contains("\"gone\"") == true)
    }

    @Test func aScriptLinkedTwiceIsReported() throws {
        let problem = try #require(
            AgentCodeCheck.problems(in: [
                "index.html": "<p>x</p>\n<script src=\"app.js\"></script>\n<script src=\"./app.js\"></script>",
                "app.js": "const a = 1;",
            ]).first)
        #expect(problem.line == 3)
        #expect(problem.message.contains("a second time"))
    }

    @Test func idsMadeAtRunTimeAreNotGuessed() {
        for source in [
            "el.id = 'card' + index; document.getElementById('card1');",
            "root.innerHTML = `<p id=\"card${index}\"></p>`; document.getElementById('card1');",
            "document.getElementById('made'); el.id = 'made';",
            "html += '<p id=\"' + name + '\">'; document.getElementById('card1');",
            "el.setAttribute('id', 'card' + 1); document.getElementById('card1');",
        ] {
            #expect(
                AgentCodeCheck.problems(in: ["index.html": "<main></main>", "app.js": source]) == [],
                "\(source)")
        }
    }

    /// «Show how many there are»: the place is on the page, the code is not.
    @Test func aPlaceNobodyFillsIsReported() {
        func problems(_ body: String, _ script: String) -> [AgentProblem] {
            AgentCodeCheck.problems(in: [
                "index.html": "<body>\(body)<script>\(script)</script></body>"
            ])
        }
        let place = "<p>Дел: <span id=\"count\">0</span></p>"
        let found = problems(place, "let items = [];")
        #expect(found.count == 1 && found.first?.isBlocking == false)
        #expect(found.first?.message.contains("id=\"count\"") == true)

        let lookup = "const badge = document.getElementById('count');"
        #expect(problems(place, lookup).count == 1)
        #expect(problems(place, lookup + " badge.textContent = 1;") == [])
        #expect(problems(place, "document.getElementById('count').textContent = 1;") == [])
        #expect(problems(place, "document.querySelector('span').textContent = 1;") == [])
        #expect(problems("<h1 id=\"title\">Дела</h1>", "let items = [];") == [])
        #expect(
            problems("<div id=\"cell-1\"></div>", "document.getElementById('cell-' + 1).textContent = 1;")
                == [])
    }

    @Test func aProjectWithoutAPageCannotStart() {
        #expect(AgentCodeCheck.problems(in: ["app.js": "1"]).map(\.path) == ["index.html"])
        #expect(AgentCodeCheck.problems(in: [:]).isEmpty)
    }

    @Test func referencesResolveFromTheFolderOfThePage() {
        #expect(MiniAppReference("../js/app.js?v=2", from: "pages/index.html") == .local("js/app.js"))
        #expect(MiniAppReference("./app.js", from: "index.html") == .local("app.js"))
        #expect(MiniAppReference("//cdn.com/a.js", from: "index.html") == .remote)
        #expect(MiniAppReference("data:,x", from: "index.html") == .embedded)
    }
}
