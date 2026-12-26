import Foundation
import os

/// Finished small apps, one for every kind people ask for most. A model of two
/// billion weights writes a game from nothing badly, but it changes a working
/// one well. It also copies words, so the texts are in the language of the
/// request: `{{Add|Добавить}}`.
nonisolated enum AgentRecipe: String, CaseIterable, Sendable {
    /// Things that are added, marked and removed.
    case list
    /// Entries of a few fields, named in one line of the script. Fits what has
    /// no sample of its own.
    case records
    /// Fields and a result that follows them.
    case form
    /// The body mass index.
    case body
    /// A sum and a share of it chosen with buttons.
    case percent
    /// Digits and signs, the one every phone has.
    case calculator
    /// One value in different units.
    case converter
    /// Work and rest that follow each other.
    case timer
    /// A countdown with a choice of times.
    case countdown
    /// Time that runs up, with marks.
    case stopwatch
    /// One number that is changed by hand.
    case tally
    /// A number for every day and a goal.
    case counter
    /// Sums with notes and a total.
    case money
    /// Entries with a date and a choice.
    case diary
    /// The days before a date.
    case until
    /// Something chosen by chance.
    case random
    /// One of the options the person keeps in the app.
    case pick
    /// A random string with a length and a copy button.
    case password
    /// A secret and hints.
    case guess
    /// A board of cells that are pressed.
    case board
    /// Cards turned over two at a time.
    case pairs
    /// A game on a canvas that moves by itself.
    case arcade
    /// Questions one after another.
    case quiz
    /// Something to read: a site, an invitation, a menu.
    case page

    /// By the words that say what the app does.
    static func matching(_ request: String) -> AgentRecipe {
        named(in: request) ?? .records
    }

    /// The kind of app the request names; nil for a greeting or a new idea.
    static func named(in request: String) -> AgentRecipe? {
        if request.lowercased().contains(daysBefore) { return .until }
        let words = request.lowercased().split { !$0.isLetter && !$0.isNumber }
        let recipe = order.first { entry in
            words.contains { word in entry.stems.contains { word.hasPrefix($0) || $0 == word + "$" } }
        }?.recipe
        // «Список фильмов с оценкой» is not only marked off.
        if recipe == .list, wantsFields(request), !words.contains(where: { word in
            tasks.contains { word.hasPrefix($0) || $0 == word + "$" }
        }) {
            return .records
        }
        // «Случайное имя» is one of the names, «случайное число» is not.
        if recipe == .random, request.lowercased().contains(#/случайн|random/#),
            !request.lowercased().contains(#/числ|цифр|number|digit/#)
        {
            return .pick
        }
        // «Калькулятор калорий» counts by a formula, «калькулятор» adds.
        return recipe == .form && request.lowercased().contains(plainCalculator)
            ? .calculator : recipe
    }

    nonisolated(unsafe) private static let plainCalculator =
        #/калькулятор\s*(?:$|[.,!:;(]|со?\s|как\s)|(?:^|\b(?:a|an|the|me|my|simple|basic|nice|normal|regular)\s+)calculator\b/#

    /// «Отсчёт до отпуска», «сколько дней до Нового года», but not «таймер».
    nonisolated(unsafe) private static let daysBefore =
        #/(?:отсч[её]т\p{L}*|осталось|дней|дни)\s+(?:\p{L}+\s+)?до\s+\p{L}|(?:countdown|days)\s+(?:left\s+)?(?:to|until|till|before)\s/#

    /// Beginnings of words; one with `$` is a whole word: «дела», not «делать».
    private static let order: [(recipe: AgentRecipe, stems: [String])] = [
        (.records, ["показани", "readings", "каталог", "catalog", "коллекц", "collection"]),
        (.arcade, ["змейк", "snake", "аркад", "арканоид", "arcade", "тетрис", "tetris", "понг",
            "pong", "flappy", "гонк", "лови", "ловить", "прыга", "уворач", "стреля", "breakout"]),
        (.pairs, ["пару", "пары", "мемори", "memory", "одинаков", "pairs", "matching"]),
        (.board, ["крестик", "нолик", "tic$", "пятнашк", "сапёр", "сапер", "minesweeper", "2048",
            "судоку", "sudoku", "шашк", "шахмат", "chess"]),
        (.quiz, ["викторин", "quiz", "тест", "вопрос", "карточк", "карточек", "flashcard", "загадк", "загадок", "экзамен",
            "trivia"]),
        (.stopwatch, ["секундомер", "stopwatch"]),
        (.timer, ["помодоро", "pomodoro", "фокус", "focus", "интервал", "interval"]),
        (.countdown, ["таймер", "timer", "отсчёт", "отсчет", "countdown", "будильник", "медитац",
            "дыхан", "breath"]),
        (.converter, ["конверт", "convert", "переводи", "перевод"]),
        (.percent, ["чаев", "tip", "скидк", "скидок", "discount", "процент", "percent", "ндс", "vat",
            "налог"]),
        (.body, ["индекс", "имт", "bmi"]),
        (.form, ["калькулятор", "calculator", "рассчит", "посчита", "calculate", "формул"]),
        (.guess, ["угада", "guess"]),
        (.password, ["парол", "password", "passcode"]),
        (.pick, ["выбира", "выбер", "жреби", "решалк", "choose", "picker"]),
        (.random, ["генератор", "generator", "случайн", "random", "кубик", "dice", "монетк",
            "монеток", "coin", "камень"]),
        (.money, ["расход", "доход", "трат", "бюджет", "деньг", "денег", "копилк", "долг", "expense",
            "budget", "money", "spend"]),
        (.diary, ["дневник", "diary", "journal", "настроен", "mood", "сон$", "сны$", "снов$"]),
        (.page, ["сайт", "страниц", "лендинг", "визитк", "визиток", "портфолио", "резюме", "приглашен",
            "открытк", "открыток", "меню", "site", "website", "landing", "page", "portfolio", "invitation"]),
        (.board, ["игра", "игру", "игры", "game"]),
        (.counter, ["вода", "воды", "воду", "water", "стакан", "привыч", "habit", "отжиман",
            "приседан", "pushup", "шаги", "шагов", "steps", "трекер", "tracker"]),
        (.tally, ["счётчик", "счетчик", "counter", "tally"]),
        (.list, ["список", "списк", "list"] + tasks),
    ]

    /// Things that are done and marked, whatever else they have.
    private static let tasks = [
        "покупк", "покупок", "задач", "дела$", "дел$", "чек", "shopping", "todo", "task", "checklist",
    ]

    /// The request says more about an entry than its name: «список фильмов
    /// *с оценкой*». What every list can do already does not count.
    static func wantsFields(_ request: String) -> Bool {
        guard let start = request.firstMatch(of: #/[:,.;]|\s(?:со?|где|with|where)\s/#) else {
            return false
        }
        return request[start.range.upperBound...].lowercased().split { !$0.isLetter }
            .contains { word in
                word.count > 3 && !granted.contains { word.hasPrefix($0) }
            }
    }

    private static let granted = [
        "пуст", "можно", "нужн", "хочу", "чтоб", "сохран", "запом", "проп", "добав", "удал",
        "отме", "купл", "выполн", "сдела", "вычёрк", "вычерк", "галоч", "кноп", "спис", "прост", "красив", "удобн", "телефон",
        "пожалуйста", "keep", "save", "remember", "should", "that", "with", "button", "adding",
        "delet", "remov", "check", "mark", "list", "simple", "nice", "please", "phone",
    ]

    /// What has to change for another subject. A small model that is told the
    /// line changes it, and otherwise repeats the file as it is.
    func hint(for request: String) -> String? {
        let hint: String? =
            switch self {
            case .records:
                "The line `const fields` must change: put there what one entry of this app has, "
                    + "the main thing first. The form and the list follow it."
            case .random: "The line `const sides` must change: put there what this app chooses from."
            case .quiz: "The questions and the answers must change to the subject of the request."
            case .form:
                "The labels, the ids and the formula in render() must change: one field for each "
                    + "number this app needs, and the formula of what the user wants to know."
            default: nil
            }
        guard let hint, self == .records || !isAbout(request) else { return nil }
        return ChatContextPlanner.isMostlyCyrillic(request)
            ? hint + " Every word on the page is in Russian." : hint
    }

    /// What to ask the model before it writes. The answer becomes the line
    /// `const fields` of the sample.
    func question(for request: String) -> UtilityRequest? {
        guard self == .records else { return nil }
        let isRussian = ChatContextPlanner.isMostlyCyrillic(request)
        var question = UtilityRequest(prompt: ToolSupport.shortened(request, limit: 400), maxTokens: 40)
        question.instructions =
            "You name the fields of a small app that keeps records. Answer with two to four short "
            + "names in \(isRussian ? "Russian" : "English"), the main thing first, separated by "
            + "commas."
        question.examples = (isRussian ? Self.russianFields : Self.englishFields).flatMap {
            [ConversationTurn(role: .user, text: $0), ConversationTurn(role: .assistant, text: $1)]
        }
        return question
    }

    private static let russianFields = [
        ("Список гостей с телефонами", "Гость, Телефон"),
        ("Коллекция монет: из какой страны и какого года", "Монета, Страна, Год"),
        ("Сделай приложение для учёта ремонта машины", "Работа, Дата, Пробег, Цена"),
        ("Кому я должен деньги", "Имя, Сумма, Срок"),
    ]

    private static let englishFields = [
        ("Guest list with phone numbers", "Guest, Phone"),
        ("Coin collection: which country and year", "Coin, Country, Year"),
        ("Make an app for car repairs", "Work, Date, Mileage, Price"),
        ("Who I owe money to", "Name, Amount, Due date"),
    ]

    /// «Фильм, Оценка (1–5)» → «Фильм», «Оценка». The smallest model goes on
    /// to explain itself: the first line counts, up to a dash.
    static func words(in answer: String) -> [String] {
        let line = answer.replacing("</think>", with: "\n").split(separator: "\n")
            .first { !$0.allSatisfy(\.isWhitespace) } ?? ""
        let list = line.replacing(#/\s*\([^)]*\)?/#, with: "").prefix { !"—–".contains($0) }
        var words: [String] = []
        for item in list.split(separator: ",") {
            let word = item.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            guard !word.isEmpty else { continue }
            // It goes into a script and into the page.
            guard word.count <= 30, !word.contains(where: { "<>'\"`\\{}&:;".contains($0) }) else {
                return []
            }
            let name = word.prefix(1).uppercased() + word.dropFirst()
            if !words.contains(name) { words.append(name) }
        }
        return words.count > 1 ? Array(words.prefix(5)) : []
    }

    /// The sample itself was asked for: «кубик», «цена поездки».
    func isAbout(_ request: String) -> Bool {
        guard let title = page(inRussian: ChatContextPlanner.isMostlyCyrillic(request))?
            .firstMatch(of: #/<title>([^<]*)<\/title>/#)?.output.1
        else { return false }
        return Self.shareWords(String(title), request)
    }

    static func shareWords(_ title: String, _ request: String) -> Bool {
        let request = request.lowercased()
        return title.lowercased().split { !$0.isLetter }
            .contains { $0.count > 2 && request.contains($0.prefix(4)) }
    }

    /// The page for this request. These samples fit any subject, so they get
    /// their name from it: the smallest model may change nothing else.
    func page(for request: String, words: [String] = []) -> String? {
        var page = page(inRussian: ChatContextPlanner.isMostlyCyrillic(request))
        if self == .records, !words.isEmpty {
            let names = words.map { "'\($0)'" }.joined(separator: ", ")
            page = page?.replacing(#/const fields = \[[^\]]*\];/#, with: "const fields = [\(names)];")
        }
        guard [.list, .records, .pick, .until].contains(self), let title = Self.title(from: request) else {
            return page
        }
        let text = title.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
        return page?
            .replacing(#/<title>[^<]*<\/title>/#, with: "<title>\(text)</title>")
            .replacing(#/<h1>[^<]*<\/h1>/#, with: "<h1>\(text)</h1>")
    }

    /// «Сделай мне таблицу подарков, пусть сохраняется» → «Таблица подарков».
    static func title(from request: String) -> String? {
        var text = request.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix { !":.,!?;\n".contains($0) }[...]
        var isObject = false
        while let match = text.prefixMatch(of: introduction) {
            text = text[match.range.upperBound...]
            isObject = true
        }
        var words = text.split(separator: " ").map(String.init)
        // «Таблицу» is the object of «сделай»; a name has another ending.
        if isObject, let first = words.first, let ending = ["у": "а", "ю": "я"][first.suffix(1)] {
            words[0] = first.dropLast() + ending
        }
        while words.joined(separator: " ").count > 40 { words.removeLast() }
        let title = words.joined(separator: " ")
        guard title.count > 2, !emptyNames.contains(title.lowercased()) else { return nil }
        return title.prefix(1).uppercased() + title.dropFirst()
    }

    private static let emptyNames: Set = [
        "приложение", "мини-приложение", "программа", "app", "mini app", "mini-app", "something",
        "что-нибудь",
    ]

    nonisolated(unsafe) private static let introduction =
        #/(?i)(?:пожалуйста|сделай\p{L}*|созда[йт]\p{L}*|напиши\p{L}*|собери\p{L}*|нуж\p{L}+|хочу|мне|прост\p{L}+|небольш\p{L}+|удобн\p{L}+|please|make|build|create|write|i|want|need|me|an?|the|my|simple)\s+/#

    /// The whole page of the example; nil when the bundle lacks it.
    func page(inRussian: Bool) -> String? {
        guard let url = Bundle.main.url(forResource: "recipe-\(rawValue)", withExtension: "html")
        else { return nil }
        do {
            return try String(contentsOf: url, encoding: .utf8)
                .replacing(#/\{\{([^|{}]*)\|([^|{}]*)\}\}/#) { inRussian ? $0.output.2 : $0.output.1 }
        } catch {
            AppLog.app.error("A recipe cannot be read: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

/// Whether a message to the chat asks for an app rather than for a text.
nonisolated enum AppRequestDetector {
    static func asksForApp(_ text: String) -> Bool {
        let text = text.lowercased()
        // «Напиши приложение к договору» is a document.
        guard !text.contains(#/приложени\p{L}*\s+(?:к|№|\d)/#) else { return false }
        return text.contains(pattern)
    }

    /// Whether a message to the agent, which only makes apps, asks for one:
    /// «сделай список покупок» does, «привет» does not.
    static func ordersWork(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") else {
            return false
        }
        return AgentRecipe.named(in: text) != nil
            || text.lowercased().contains(
                #/(?:^|[^\p{L}])(?:сдела[йт]|созда[йт]|напиш|собер|запрограммир|нужн|хочу|make|build|create|write|need|want)/#)
    }

    /// A verb, at most three words, and a thing that can only be a program.
    nonisolated(unsafe) private static let pattern =
        #/(?:^|[^\p{L}])(?:сдела[йт]\p{L}*|созда[йт]\p{L}*|напиши\p{L}*|собер\p{L}*|запрограммир\p{L}*|make|build|create|write|code)\s+(?:[\p{L}\-«»"]+\s+){0,3}?(?:мини-?приложени[ея]|приложени[ея]|игр[ую]|игрушку|калькулятор|таймер|секундомер|трекер|конвертер|конвертор|викторину|змейк[уа]|app|game|calculator|timer|stopwatch|tracker|converter|quiz)(?![\p{L}])/#
}
