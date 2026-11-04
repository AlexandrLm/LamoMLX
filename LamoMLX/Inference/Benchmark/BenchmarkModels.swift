import Foundation

nonisolated enum BenchmarkCategory: String, CaseIterable, Hashable, Sendable {
    case math = "Математика"
    case reasoning = "Логика"
    case language = "Русский язык"
    case code = "Код"
    case extraction = "Извлечение"
    case knowledge = "Знания"
    case translation = "Перевод"
    case instruction = "Инструкции"

    var title: String {
        switch self {
        case .math: String(localized: "Математика")
        case .reasoning: String(localized: "Логика")
        case .language: String(localized: "Русский язык")
        case .code: String(localized: "Код")
        case .extraction: String(localized: "Извлечение")
        case .knowledge: String(localized: "Знания")
        case .translation: String(localized: "Перевод")
        case .instruction: String(localized: "Инструкции")
        }
    }
}

/// How an answer is verified. Checks are deliberately stricter than "contains
/// a digit somewhere" where that would hide a wrong answer.
nonisolated enum BenchmarkCheck: Equatable, Sendable {
    case number(Int)
    case contains(String)
    case allWords([String])
    case json([String: String])

    var expectedDescription: String {
        switch self {
        case .number(let value):
            return String(localized: "число \(value)")
        case .contains(let value):
            return String(localized: "«\(value)»")
        case .allWords(let words):
            return String(localized: "все слова: \(words.joined(separator: ", "))")
        case .json(let fields):
            let pairs = fields.keys.sorted().map { "\($0): \(fields[$0] ?? "")" }
            return "JSON · " + pairs.joined(separator: ", ")
        }
    }
}

nonisolated struct BenchmarkCase: Identifiable, Sendable {
    let id: String
    let title: String
    let category: BenchmarkCategory
    let prompt: String
    let check: BenchmarkCheck

    var displayTitle: String {
        switch id {
        case "math-basket": String(localized: "Составная задача")
        case "math-order": String(localized: "Порядок действий")
        case "logic-roses": String(localized: "Логический вывод")
        case "language-spelling": String(localized: "Орфография")
        case "code-python": String(localized: "Приоритет операций")
        case "extraction-json": String(localized: "Извлечение в JSON")
        case "knowledge-planets": String(localized: "Факт")
        case "translation-cat": String(localized: "Перевод")
        case "instruction-capital": String(localized: "Столица")
        default: title
        }
    }
}

nonisolated struct BenchmarkCaseResult: Identifiable, Sendable {
    let id: String
    let title: String
    let category: BenchmarkCategory
    let passed: Bool
    let answer: String
    let durationSeconds: Double
    let timeToFirstToken: Double
    let tokensPerSecond: Double
    let error: String?

    var displayTitle: String {
        switch id {
        case "math-basket": String(localized: "Составная задача")
        case "math-order": String(localized: "Порядок действий")
        case "logic-roses": String(localized: "Логический вывод")
        case "language-spelling": String(localized: "Орфография")
        case "code-python": String(localized: "Приоритет операций")
        case "extraction-json": String(localized: "Извлечение в JSON")
        case "knowledge-planets": String(localized: "Факт")
        case "translation-cat": String(localized: "Перевод")
        case "instruction-capital": String(localized: "Столица")
        default: title
        }
    }
}

nonisolated struct BenchmarkResult: Identifiable, Sendable {
    let id: UUID
    let model: ModelVariant
    let suiteVersion: String
    let score: Int
    let caseCount: Int
    let tokensPerSecond: Double
    let timeToFirstToken: Double
    let loadSeconds: Double
    let memoryBytes: Int
    let caseResults: [BenchmarkCaseResult]
    let error: String?

    init(
        model: ModelVariant,
        suiteVersion: String,
        score: Int,
        caseCount: Int,
        tokensPerSecond: Double,
        timeToFirstToken: Double,
        loadSeconds: Double,
        memoryBytes: Int,
        caseResults: [BenchmarkCaseResult] = [],
        error: String?
    ) {
        self.id = UUID()
        self.model = model
        self.suiteVersion = suiteVersion
        self.score = score
        self.caseCount = caseCount
        self.tokensPerSecond = tokensPerSecond
        self.timeToFirstToken = timeToFirstToken
        self.loadSeconds = loadSeconds
        self.memoryBytes = memoryBytes
        self.caseResults = caseResults
        self.error = error
    }
}
