import Foundation

/// What the user asked, as retrieval and the answer mode need it.
nonisolated struct NotebookQuery: Sendable, Equatable {
    nonisolated enum Intent: Sendable, Equatable {
        /// A specific question answered by a few passages.
        case lookup
        /// "О чём документ", "кратко", "основные идеи".
        case overview
        /// "Сравни", "чем отличается".
        case compare
        /// "Перечисли все", "какие есть".
        case enumerate
        /// "Что на странице 12", "глава 3".
        case navigation(page: Int?, section: String?)

        var isGlobal: Bool {
            switch self {
            case .overview, .compare, .enumerate: true
            case .lookup, .navigation: false
            }
        }
    }

    /// The text as typed.
    let text: String
    /// Text used for retrieval: a short follow-up is completed with the
    /// previous question so "а во второй главе?" still finds something.
    let searchText: String
    let intent: Intent
    /// "ru", "en", … for the answer language instruction.
    let language: String?
    let stems: Set<String>
    let isFollowUp: Bool

    /// FTS5 expression: every informative word as a quoted prefix term, OR-ed.
    /// Stemming happens inside the tokenizer for both index and query.
    var ftsExpression: String {
        Self.ftsExpression(for: searchText)
    }

    static func ftsExpression(for text: String) -> String {
        var seen = Set<String>()
        let terms = TextTokens.words(in: text)
            .filter(TextTokens.isInformative)
            .map { $0.lowercased().filter { $0 != "\"" } }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(24)
        return terms.map { "\"\($0)\"*" }.joined(separator: " OR ")
    }
}

nonisolated enum QueryAnalyzer {
    static func analyze(_ text: String, previousQuestion: String? = nil) -> NotebookQuery {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let intent = intent(of: lower)
        let language = NotebookText.language(of: trimmed)
            ?? (trimmed.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
                ? "ru" : nil)

        let stems = TextTokens.informativeStems(trimmed)
        let followUp = previousQuestion != nil && isFollowUp(lower, stemCount: stems.count)
        let searchText: String
        if followUp, let previousQuestion {
            searchText = trimmed + "\n" + previousQuestion
        } else {
            searchText = trimmed
        }
        return NotebookQuery(
            text: trimmed, searchText: searchText, intent: intent, language: language,
            stems: TextTokens.informativeStems(searchText), isFollowUp: followUp)
    }

    static func intent(of lower: String) -> NotebookQuery.Intent {
        if let navigation = navigation(lower) { return navigation }

        let compare = [
            "сравни", "сравнение", "чем отлича", "разниц", "отличия между", "compare",
            "difference between", "differences between", " vs ", " versus ",
        ]
        if compare.contains(where: lower.contains) { return .compare }

        let overview = [
            "о чём", "о чем", "кратко", "перескажи", "пересказ", "резюме", "основные идеи",
            "основные мысли", "основные положения", "основные выводы", "главные идеи",
            "главная мысль", "главное", "ключевые идеи", "ключевые мысли", "суть ",
            "в целом", "обзор",
            "summary", "summarize", "summarise", "overview", "main idea", "key points",
            "what is this", "tl;dr", "tldr", "выжимк", "конспект",
        ]
        if overview.contains(where: lower.contains) { return .overview }

        let enumerate = [
            "перечисли", "список всех", "все ", "какие есть", "list all", "list every",
            "enumerate", "all the ",
        ]
        if enumerate.contains(where: { lower.hasPrefix($0) || lower.contains(" " + $0) }) {
            return .enumerate
        }
        return .lookup
    }

    /// "страница 12", "стр. 12", "на 12 странице", "page 12", "глава 3",
    /// "раздел 2.1", "chapter 3".
    static func navigation(_ lower: String) -> NotebookQuery.Intent? {
        let pagePatterns = [
            #"(?:страниц[аеуыи]?|стр\.?)\s*(\d{1,4})"#,
            #"(\d{1,4})\s*(?:-?й|-?ой)?\s*страниц"#,
            #"\bpage\s*(\d{1,4})"#,
            #"\bp\.\s*(\d{1,4})"#,
        ]
        for pattern in pagePatterns {
            if let value = firstNumber(lower, pattern: pattern) {
                return .navigation(page: max(0, value - 1), section: nil)
            }
        }
        let sectionPatterns = [
            #"(?:глав[аеуы]|раздел[аеу]?|пункт[аеу]?|параграф[аеу]?|chapter|section)\s*(\d{1,3}(?:\.\d{1,3})*)"#,
        ]
        for pattern in sectionPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
                let match = regex.firstMatch(
                    in: lower, range: NSRange(lower.startIndex..., in: lower)),
                let range = Range(match.range(at: 1), in: lower)
            {
                return .navigation(page: nil, section: String(lower[range]))
            }
        }
        return nil
    }

    private static func firstNumber(_ text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return Int(text[range])
    }

    /// Short questions that lean on the previous turn: "а почему?",
    /// "подробнее", "а во второй главе?", "what about X?".
    static func isFollowUp(_ lower: String, stemCount: Int) -> Bool {
        let markers = [
            "а ", "и ", "ещё", "еще", "подробнее", "почему", "зачем", "это ", "этого", "этом",
            "он ", "она ", "оно ", "они ", "его", "её", "их ", "там", "тут", "такой", "такая",
            "what about", "and ", "why", "it ", "that ", "this ", "them", "more",
        ]
        let words = lower.split(whereSeparator: \.isWhitespace).count
        if stemCount <= 1 { return true }
        return words <= 7 && markers.contains { lower.hasPrefix($0) || lower.contains(" " + $0) }
    }
}
