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

    /// The model added a button to the sample and called it done.
    @Test func aSampleThatWasLeftAsItIsIsNoticed() throws {
        let sample = try #require(AgentRecipe.form.page(inRussian: true))
        func problems(_ request: String, html: String) -> [AgentProblem] {
            AgentRequestCheck.problems(
                request: request,
                project: MiniAppProject(files: [MiniAppFile(path: "index.html", content: html)!]),
                baseline: MiniAppProject(files: []))
        }
        #expect(problems("Калькулятор калорий", html: sample).first?.message.contains("Цена поездки") == true)
        #expect(problems("Калькулятор поездки", html: sample) == [])
        #expect(problems("Калькулятор калорий", html: sample.replacing("Цена поездки", with: "Калории")) == [])
        // Only the name in the head was changed.
        #expect(problems(
            "Калькулятор калорий", html: sample.replacing("<title>Цена поездки", with: "<title>Калории")
        ).count == 1)
    }

    /// It has the right name, so nothing else would tell it from a finished app.
    @Test(arguments: [
        ("Список фильмов с оценкой от 1 до 5", true), ("Тренировка: упражнения и подходы", true),
        ("Расписание уроков", true), ("Сделай список покупок, пусть сохраняется", false),
        ("Список дел с приоритетом", true), ("Список дел с кнопкой удаления", false),
        ("Make a shopping list, please keep it", false),
    ])
    func aPlainListIsNotEnoughForMore(request: String, isPlain: Bool) throws {
        let recipe = AgentRecipe.matching(request)
        let sample = try #require(recipe.page(for: request))
        func isSample(_ html: String) -> Bool {
            AgentRequestCheck.isSample(
                MiniAppProject(files: [MiniAppFile(path: "index.html", content: html)!]), for: request)
        }
        #expect(isSample(sample.replacing("    ", with: "  ")) == isPlain)
        // Another layout is not another app.
        #expect(isSample(sample.replacing("<ul id", with: "<h2>Всё</h2><ul id")) == isPlain)
        #expect(!isSample(sample.replacing("<script>", with: "<script>let more = 1;")))
    }

    /// The words after the colon are the fields of a calculation.
    @Test func aForgottenFieldIsReported() {
        func problems(_ request: String) -> [String] {
            AgentRequestCheck.problems(
                request: request,
                project: MiniAppProject(files: [
                    MiniAppFile(
                        path: "index.html",
                        content: "<title>Бензин</title><label>Расстояние, км</label><label>Расход</label>")!
                ]),
                baseline: MiniAppProject(files: [])
            ).map(\.message)
        }
        let found = problems("Калькулятор бензина: расстояние, расход на 100 км, цена литра")
        #expect(found.count == 1 && found.first?.contains("\"цена литра\"") == true)
        #expect(problems("Калькулятор бензина: расстояние и расход") == [])
        #expect(problems("Список дел: добавлять, удалять") == [])
    }

    @Test func aPromiseToKeepTheDataIsChecked() throws {
        let request = "Список покупок. Пусть сохраняется."
        let problem = try #require(check(request, html: page, script: "let items = [];").first)
        #expect(problem.message.contains("localStorage"))
        #expect(check(request, html: page, script: "localStorage.setItem('a', 1);") == [])
        #expect(check("Список покупок", html: page, script: "let items = [];") == [])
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
