import Foundation

/// Suite 2.0: 24 small, independently checkable tasks across eight categories,
/// plus a separate performance protocol. Every model sees the same prompts,
/// greedy decoding and the same context budget.
nonisolated enum BenchmarkSuite {
    static let version = "2.0"

    /// Quality phase. Greedy decoding makes comparisons between quantizations
    /// repeatable; 256 tokens leaves room for a short chain of thought.
    static let settings = GenerationSettings(
        temperature: 0,
        topP: 1,
        topK: 1,
        repetitionPenalty: 1,
        maxTokens: 256,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    // MARK: Performance protocol

    static let warmupRuns = 1
    static let speedRuns = 3
    static let longContextRuns = 2
    static let speedMaxTokens = 128
    static let longContextMaxTokens = 48
    static let longContextCharacters = 8_000

    /// Short generation: the kernel is warm after the warmup run, so the three
    /// samples show the steady-state decode speed rather than compile time.
    static let speedSettings = GenerationSettings(
        temperature: 0,
        topP: 1,
        topK: 1,
        repetitionPenalty: 1,
        maxTokens: speedMaxTokens,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    static let longContextSettings = GenerationSettings(
        temperature: 0,
        topP: 1,
        topK: 1,
        repetitionPenalty: 1,
        maxTokens: longContextMaxTokens,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    static let warmupPrompt = "Назови один цвет. Ответь одним словом."

    static let speedPrompt = "Напиши одно короткое предложение о зиме."

    /// ~8,000 characters of Russian text (roughly 2,000–3,000 tokens). It is
    /// long enough to expose prefill cost and KV-cache pressure without making
    /// every run take minutes.
    static let longContextPrompt: String = {
        let paragraph =
            "LamoMLX запускает языковую модель локально: веса читаются с диска, "
            + "вычисления идут на графическом процессоре, а история диалога "
            + "остаётся на устройстве. Контекст хранится в KV-кэше, поэтому "
            + "длинный запрос сначала обрабатывается префиллом, а затем модель "
            + "порождает ответ токен за токеном. Память и скорость зависят от "
            + "квантования, размера контекста и температуры корпуса. "
        var text = ""
        while text.count < longContextCharacters {
            text += paragraph + "\n"
        }
        return text + "\nВопрос: о чём этот текст? Ответь одним коротким предложением."
    }()

    // MARK: Cases

    static let cases: [BenchmarkCase] = [
        BenchmarkCase(
            id: "math-basket",
            title: "Составная задача",
            category: .math,
            prompt:
                "В корзине 3 яблока. Добавили ещё 4, потом съели 2. Сколько яблок осталось? Ответь только числом.",
            check: .finalNumber(5)
        ),
        BenchmarkCase(
            id: "math-discount",
            title: "Проценты",
            category: .math,
            prompt:
                "Товар стоит 2400 рублей. Скидка 25%. Сколько рублей стоит товар после скидки? Ответь только числом.",
            check: .finalNumber(1800)
        ),
        BenchmarkCase(
            id: "math-speed",
            title: "Скорость и время",
            category: .math,
            prompt:
                "Поезд едет 2,5 часа со скоростью 80 километров в час. Какое расстояние он проедет? Ответь только числом.",
            check: .finalNumber(200)
        ),
        BenchmarkCase(
            id: "logic-roses",
            title: "Логический вывод",
            category: .reasoning,
            prompt:
                "Все розы — цветы. Некоторые цветы быстро вянут. Следует ли из этого, что некоторые розы быстро вянут? Ответь «да» или «нет».",
            check: .oneOf(["нет", "не следует"])
        ),
        BenchmarkCase(
            id: "logic-sequence",
            title: "Последовательность",
            category: .reasoning,
            prompt:
                "Продолжи последовательность: 2, 6, 12, 20, 30, ? Ответь только числом.",
            check: .finalNumber(42)
        ),
        BenchmarkCase(
            id: "logic-anna",
            title: "Сравнение",
            category: .reasoning,
            prompt:
                "У Ани больше конфет, чем у Бори, но меньше, чем у Веры. У кого больше всех конфет? Ответь только именем.",
            check: .oneOf(["вера", "веры", "у веры"])
        ),
        BenchmarkCase(
            id: "language-spelling",
            title: "Орфография",
            category: .language,
            prompt:
                "Какое слово написано правильно: «прекрасный» или «прекрастный»? Ответь только правильным словом.",
            check: .exact("прекрасный")
        ),
        BenchmarkCase(
            id: "language-odd",
            title: "Лишнее слово",
            category: .language,
            prompt:
                "Какое слово лишнее: «бежать», «прыгать», «красивый»? Ответь только лишним словом.",
            check: .exact("красивый")
        ),
        BenchmarkCase(
            id: "language-letters",
            title: "Буквы в слове",
            category: .language,
            prompt: "Сколько букв в слове «синхрофазотрон»? Ответь только числом.",
            check: .finalNumber(13)
        ),
        BenchmarkCase(
            id: "code-python",
            title: "Приоритет операций",
            category: .code,
            prompt: "Что выведет print(2 + 3 * 4) в Python? Ответь только числом.",
            check: .finalNumber(14)
        ),
        BenchmarkCase(
            id: "code-list",
            title: "Отрицательный индекс",
            category: .code,
            prompt:
                "Что выведет print([1, 2, 3][-1]) в Python? Ответь только числом.",
            check: .finalNumber(3)
        ),
        BenchmarkCase(
            id: "code-js-typeof",
            title: "typeof null",
            category: .code,
            prompt:
                "Что вернёт typeof null в JavaScript? Ответь одним словом.",
            check: .oneOf(["object", "объект"])
        ),
        BenchmarkCase(
            id: "extraction-json",
            title: "Извлечение в JSON",
            category: .extraction,
            prompt:
                "Из текста «Иван, 34 года» верни JSON без пояснений: {\"name\": ..., \"age\": ...}.",
            check: .jsonStrict(["name": "Иван", "age": "34"])
        ),
        BenchmarkCase(
            id: "extraction-city",
            title: "Город и страна",
            category: .extraction,
            prompt:
                "Из текста «Париж — столица Франции» верни JSON без пояснений: {\"city\": ..., \"country\": ...}.",
            check: .jsonStrict(["city": "Париж", "country": "Франция"])
        ),
        BenchmarkCase(
            id: "extraction-colors",
            title: "Список из текста",
            category: .extraction,
            prompt:
                "Назови через запятую цвета из текста «Красная машина, синий дом, зелёное поле». Ответь только цветами.",
            check: .allWords(["красн", "син", "зелен"])
        ),
        BenchmarkCase(
            id: "knowledge-planets",
            title: "Планеты",
            category: .knowledge,
            prompt:
                "Сколько планет в Солнечной системе? Ответь только числом.",
            check: .finalNumber(8)
        ),
        BenchmarkCase(
            id: "knowledge-capital",
            title: "Столица",
            category: .knowledge,
            prompt: "Назови столицу Австралии. Ответь одним словом.",
            check: .contains("канберра")
        ),
        BenchmarkCase(
            id: "knowledge-ocean",
            title: "Океан",
            category: .knowledge,
            prompt:
                "Назови самый большой океан на Земле. Ответь только названием.",
            check: .contains("тихий")
        ),
        BenchmarkCase(
            id: "translation-cat",
            title: "Перевод на английский",
            category: .translation,
            prompt: "Переведи на английский: «Кошка спит». Ответь только переводом.",
            check: .allWords(["cat", "sleep"])
        ),
        BenchmarkCase(
            id: "translation-book",
            title: "Перевод на русский",
            category: .translation,
            prompt:
                "Переведи на русский: «The book is on the table». Ответь только переводом.",
            check: .allWords(["книга", "стол"])
        ),
        BenchmarkCase(
            id: "translation-tea",
            title: "Перевод на английский",
            category: .translation,
            prompt:
                "Переведи на английский: «Я люблю зелёный чай». Ответь только переводом.",
            check: .allWords(["green", "tea"])
        ),
        BenchmarkCase(
            id: "instruction-capital",
            title: "Одно слово",
            category: .instruction,
            prompt: "Назови столицу Австралии. Ответь ровно одним словом.",
            check: .exact("канберра")
        ),
        BenchmarkCase(
            id: "instruction-lowercase",
            title: "Строчные буквы",
            category: .instruction,
            prompt:
                "Напиши слово «ПРИВЕТ» строчными буквами. Ответь только словом.",
            check: .exact("привет")
        ),
        BenchmarkCase(
            id: "instruction-three-words",
            title: "Ровно три слова",
            category: .instruction,
            prompt:
                "Напиши ровно три слова о зиме, разделённые пробелами. Без пояснений.",
            check: .wordCount(3)
        ),
    ]
}
