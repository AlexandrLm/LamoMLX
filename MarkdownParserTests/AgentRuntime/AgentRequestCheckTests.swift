import Testing

@testable import LamoMLX

struct AgentRequestCheckTests {
    private let page = "<h1>Счётчик</h1><button>+1</button><button>Сбросить</button>"

    @Test func aForgottenButtonIsReported() throws {
        let problems = check(
            "Добавь кнопку «−1», которая уменьшает число.", html: page,
            script: "// Кнопка «−1»\nminus.onclick = down;")
        let problem = try #require(problems.first)
        #expect(problem.path == "index.html" && !problem.isBlocking)
        #expect(problem.message.contains("\"−1\""))
    }

    @Test(arguments: [
        "Добавь кнопку «−1».", "Add a button \"-1\" please", "Кнопка «МИНУС  ОДИН» нужна",
    ])
    func aNameOnThePageOrInTheScriptIsEnough(request: String) {
        let html = page + "<button>&minus;1</button>"
        #expect(check(request, html: html, script: "b.textContent = 'Минус один';") == [])
    }

    @Test(arguments: [
        // It was there before: the person may want it gone.
        "Убери кнопку «Сбросить».",
        // Not the name of something on the page.
        "Исправь ошибку «TypeError: x is undefined».",
        "Сделай красивее",
    ])
    func otherRequestsAreNotJudged(request: String) {
        #expect(check(request, html: "<h1>Счётчик</h1>", script: "") == [])
    }

    private func check(_ request: String, html: String, script: String) -> [AgentProblem] {
        func project(_ html: String, _ script: String) -> MiniAppProject {
            MiniAppProject(
                files: [("index.html", html), ("app.js", script)].compactMap {
                    MiniAppFile(path: $0.0, content: $0.1)
                })
        }
        return AgentRequestCheck.problems(
            request: request, project: project(html, script), baseline: project(page, "start();"))
    }
}
