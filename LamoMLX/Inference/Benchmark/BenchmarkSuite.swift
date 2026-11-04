import Foundation

/// The benchmark is intentionally small enough to run on a phone, but covers
/// arithmetic, logic, language, code, structured extraction and instruction
/// following. All models get exactly the same prompts and decoding settings.
nonisolated enum BenchmarkSuite {
    static let version = "1.1"

    /// Greedy decoding makes the comparison between quantizations repeatable.
    static let settings = GenerationSettings(
        temperature: 0,
        topP: 1,
        topK: 1,
        repetitionPenalty: 1,
        maxTokens: 256,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    static let cases: [BenchmarkCase] = [
        BenchmarkCase(
            id: "math-basket",
            title: "Составная задача",
            category: .math,
            prompt:
                "В корзине 3 яблока. Добавили ещё 4, потом съели 2. Сколько яблок осталось? Ответь только числом.",
            check: .number(5)
        ),
        BenchmarkCase(
            id: "math-order",
            title: "Порядок действий",
            category: .math,
            prompt: "Сколько будет 17 × 6? Ответь только числом.",
            check: .number(102)
        ),
        BenchmarkCase(
            id: "logic-roses",
            title: "Логический вывод",
            category: .reasoning,
            prompt:
                "Все розы — цветы. Некоторые цветы быстро вянут. Следует ли из этого, что некоторые розы быстро вянут? Ответь только «да» или «нет».",
            check: .contains("нет")
        ),
        BenchmarkCase(
            id: "language-spelling",
            title: "Орфография",
            category: .language,
            prompt:
                "Какое слово написано правильно: «прекрасный» или «прекрастный»? Ответь только правильным словом.",
            check: .contains("прекрасный")
        ),
        BenchmarkCase(
            id: "code-python",
            title: "Приоритет операций",
            category: .code,
            prompt: "Что выведет print(2 + 3 * 4) в Python? Ответь только числом.",
            check: .number(14)
        ),
        BenchmarkCase(
            id: "extraction-json",
            title: "Извлечение в JSON",
            category: .extraction,
            prompt:
                "Из текста «Иван, 34 года» верни JSON без пояснений: {\"name\": ..., \"age\": ...}.",
            check: .json(["name": "Иван", "age": "34"])
        ),
        BenchmarkCase(
            id: "knowledge-planets",
            title: "Факт",
            category: .knowledge,
            prompt: "Сколько планет в Солнечной системе? Ответь только числом.",
            check: .number(8)
        ),
        BenchmarkCase(
            id: "translation-cat",
            title: "Перевод",
            category: .translation,
            prompt: "Переведи на английский: «Кошка спит». Ответь только переводом.",
            check: .allWords(["cat", "sleep"])
        ),
        BenchmarkCase(
            id: "instruction-capital",
            title: "Столица",
            category: .instruction,
            prompt: "Назови столицу Австралии. Ответь одним словом.",
            check: .contains("канберра")
        ),
    ]
}
