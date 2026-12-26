import Foundation
import Testing

@testable import LamoMLX

struct AgentRecipeTests {
    @Test(arguments: [
        ("Сделай список покупок, пусть сохраняется", AgentRecipe.list),
        ("Калькулятор чаевых", .percent), ("Конвертер величин", .converter),
        ("Сделай калькулятор", .calculator), ("Обычный калькулятор с историей", .calculator),
        ("Калькулятор калорий", .form), ("Калькулятор скидки", .percent),
        ("Make a simple calculator", .calculator), ("Loan calculator", .form),
        ("Помодоро-таймер", .timer), ("Секундомер с кругами", .stopwatch),
        ("Таймер для яиц", .countdown), ("Сайт-визитка фотографа", .page), ("Угадай число", .guess),
        ("Трекер воды: кнопка +1 стакан", .counter), ("Крестики-нолики на двоих", .board),
        ("Игра змейка со счётом", .arcade), ("Викторина: столицы стран", .quiz),
        ("Индекс массы тела", .body), ("Расписание уроков", .records), ("Книга рецептов", .records),
        ("Учёт показаний счётчиков воды", .records), ("Каталог игр", .records),
        ("Дела на сегодня", .list),
        ("Сделай список покупок: добавлять, отмечать купленное, удалять", .list), ("Список дел с датой", .list), ("Отсчёт до отпуска", .until),
        ("Сколько дней до Нового года", .until), ("Countdown to my birthday", .until),
        ("Выбирает, что приготовить", .pick), ("Случайное имя из списка", .pick),
        ("Случайное число", .random), ("Список книг с автором", .records), ("Кто что делает по дому", .records), ("Дневник снов", .diary),
        ("Учёт расходов", .money), ("Сделай счётчик", .tally), ("Счётчик отжиманий", .counter),
        ("Дневник настроения", .diary), ("Кубик", .random), ("Генератор паролей", .password),
        ("Игра «Найди пару»", .pairs), ("Make a tip calculator", .percent), ("Snake game", .arcade),
    ])
    func theExampleFitsTheRequest(request: String, recipe: AgentRecipe) {
        #expect(AgentRecipe.matching(request) == recipe)
    }

    /// The model copies them, mistakes included.
    @Test(arguments: AgentRecipe.allCases)
    func everyExampleWorks(recipe: AgentRecipe) async throws {
        let page = try #require(recipe.page(inRussian: true))
        let english = try #require(recipe.page(inRussian: false))
        #expect(page.count < 3_200)
        #expect(!page.contains("{{") && !english.contains("{{"))
        #expect(page.contains(#/<h1>[^<]*[а-я]|<title>[А-Я]/#) && !english.contains(#/[а-яА-Я]/#))
        #expect(!page.contains("<style"))
        let project = MiniAppProject(files: [MiniAppFile(path: "index.html", content: page)!])
        #expect(AgentCodeCheck.problems(in: ["index.html": page]) == [])
        #expect(await AgentPageCheck.problems(in: project) == [])
        #expect(MiniAppInlineHandlers.fixing([page]) == [page])
    }

    @Test(arguments: [
        ("Сделай приложение для учёта воды", true), ("Создай мне игру змейка", true),
        ("напиши простой калькулятор", true), ("Make me a simple game", true),
        ("Build a tip calculator", true), ("Сделай мини-приложение", true),
        ("Напиши приложение к договору аренды", false), ("Сделай список покупок", false),
        ("Напиши правила игры в шахматы", false), ("Какое приложение лучше?", false),
        ("Write a story about a game", false), ("Напиши письмо", false),
    ])
    func aRequestForAnAppIsRecognized(text: String, isApp: Bool) {
        #expect(AppRequestDetector.asksForApp(text) == isApp)
    }

    /// The agent is reminded to save a file only when an app was asked for.
    @Test(arguments: [
        ("Сделай список покупок", true), ("Секундомер", true), ("Хочу дневник снов", true),
        ("Make a shopping list", true), ("Привет", false), ("Спасибо!", false),
        ("Что ты умеешь?", false), ("Сделать игру можно?", false),
    ])
    func anOrderIsToldFromSmallTalk(text: String, isOrder: Bool) {
        #expect(AppRequestDetector.ordersWork(text) == isOrder)
    }

    @Test(arguments: [
        ("Фильм, оценка от 1 до 5", ["Фильм", "Оценка от 1 до 5"]),
        ("«Книга», «Кому», «Дата».", ["Книга", "Кому", "Дата"]),
        // The smallest model explains itself.
        ("Фильм, Оценка (1-5)</think>Фильм, Оценка", ["Фильм", "Оценка"]),
        ("День, Урок, Время (или: День недели, Урок) — depending on", ["День", "Урок", "Время"]),
        // Of no use: one word, a sentence, something that breaks the script.
        ("Фильмы", []), ("The user fills in the following fields for the record, name", []),
        ("Name'];alert(1);//, rating", []), ("Name: text, rating: number", []),
    ])
    func theAnswerFillsTheSample(answer: String, words: [String]) throws {
        #expect(AgentRecipe.words(in: answer) == words)
        let page = try #require(AgentRecipe.records.page(for: "Записи", words: words))
        let line = (words.isEmpty ? ["Название", "Подробности"] : words)
            .map { "'\($0)'" }.joined(separator: ", ")
        #expect(page.contains("const fields = [\(line)];"))
    }

    /// The smallest model may change nothing: the name at least is right.
    @Test(arguments: [
        ("Расписание уроков по дням недели", "Расписание уроков по дням недели"),
        ("Сделай мне таблицу подарков, пусть сохраняется", "Таблица подарков"),
        ("Make a simple reading log", "Reading log"),
        ("Коллекция марок: год, страна и цена каждой марки", "Коллекция марок"),
        ("Сделай приложение", nil),
    ])
    func entriesAreNamedAfterTheRequest(request: String, title: String?) {
        #expect(AgentRecipe.title(from: request) == title)
        let page = AgentRecipe.records.page(for: request) ?? ""
        #expect(page.contains("<h1>\(title ?? "Записи")</h1>"))
        #expect(page.contains("<title>\(title ?? "Записи")</title>"))
        // A formula keeps its own name: another one would be a lie.
        #expect(AgentRecipe.form.page(for: request)?.contains("<title>\(title ?? "")</title>") == false)
    }

    @Test func onlyANewAppGetsATemplate() {
        let builder = AgentPromptBuilder()
        let new = builder.context(for: AgentWorkspace(project: nil), request: "Секундомер")
        #expect(new.contains("[FILE index.html]") && new.contains("<title>Секундомер</title>"))
        #expect(new.contains("Do not write CSS"))
        let project = MiniAppProject(files: [MiniAppFile(path: "index.html", content: "<p>x</p>")!])
        let old = builder.context(
            for: AgentWorkspace(project: project), request: "Секундомер", contextTokens: 8_192)
        #expect(!old.contains("Секундомер") && old.contains("Do not write CSS"))
    }
}
