import Foundation

/// What the user asked, as retrieval and the answer mode need it.
nonisolated struct NotebookQuery: Sendable, Equatable {
    nonisolated enum Intent: Sendable, Equatable {
        /// A specific question answered by a few passages.
        case lookup
        /// "О чём документ", "перескажи", "основные идеи".
        case overview
        /// "Сравни", "чем отличается".
        case compare
        /// "Перечисли", "какие есть".
        case enumerate
        /// "Что на странице 12", "глава 3".
        case navigation(page: Int?, section: String?)
    }

    /// The text as typed.
    let text: String
    /// The question a short follow-up leans on ("А собаку?"), nil when the
    /// question stands on its own.
    let previousQuestion: String?
    let intent: Intent
    /// Asks about the documents as a whole and names no subject: "перескажи",
    /// "сравни эти отчёты". Everything else is searched for, lists and
    /// comparisons too: a summary of a section does not hold every item.
    let isAboutWholeDocuments: Bool
    /// "ru", "en", … for the answer language instruction.
    let language: String?
    /// Asks what is on a page or in a section, and nothing more specific.
    let describesPlace: Bool
    /// Informative stems of the question and of the one it leans on.
    let stems: Set<String>
    /// The question in the language of the sources, when it is another one.
    var translation: String?

    var isFollowUp: Bool { previousQuestion != nil }

    /// The question with what it leans on, for the reranker.
    var searchText: String {
        previousQuestion.map { text + "\n" + $0 } ?? text
    }

    /// Texts to search for. A follow-up is searched both on its own and with
    /// the previous question: it is only a guess that it needs one, and a
    /// change of subject must not be dragged back.
    var searchTexts: [String] {
        (isFollowUp ? [text, searchText] : [text]) + (translation.map { [$0] } ?? [])
    }

    /// Share of the question's words a passage holds, in either language.
    func coverage(in text: String, weights: [String: Double] = [:]) -> Double {
        let found = TextTokens.informativeStems(text)
        func share(_ stems: Set<String>) -> Double {
            let total = stems.reduce(0) { $0 + (weights[$1] ?? 1) }
            guard total > 0 else { return 0 }
            return stems.intersection(found).reduce(0) { $0 + (weights[$1] ?? 1) } / total
        }
        return max(share(stems), translation.map { share(TextTokens.informativeStems($0)) } ?? 0)
    }

    /// FTS5 expression: every informative word as a quoted prefix term, OR-ed.
    /// Stemming happens inside the tokenizer for both index and query.
    static func ftsExpression(for text: String) -> String {
        words(in: text).prefix(24).map(ftsTerm).joined(separator: " OR ")
    }

    static func ftsTerm(_ word: String) -> String { "\"\(word)\"*" }

    /// Informative words, lower-cased, without repeats.
    static func words(in text: String) -> [String] {
        var seen = Set<String>()
        return TextTokens.words(in: text)
            .filter(TextTokens.isInformative)
            .map { $0.lowercased() }
            .filter { seen.insert($0).inserted }
    }
}

nonisolated enum QueryAnalyzer {
    /// `titles` are the titles of the selected sources: "перескажи договор
    /// аренды" names a document, not a subject inside it.
    static func analyze(
        _ text: String, previousQuestion: String? = nil, titles: [String] = []
    ) -> NotebookQuery {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let intent = intent(of: lower)
        let language = NotebookText.language(of: trimmed)
            ?? (trimmed.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
                ? "ru" : nil)

        let own = TextTokens.informativeStems(trimmed)
        let subject = subjectStems(lower, titles: titles)
        let isWhole: Bool
        switch intent {
        case .overview:
            // With one source there is nothing else the question can be about.
            isWhole = subject.count <= (titles.count == 1 ? 1 : 0)
        case .compare, .enumerate:
            isWhole = subject.isEmpty
        case .lookup, .navigation:
            isWhole = false
        }
        var describesPlace = false
        if case .navigation = intent {
            describesPlace = subject.subtracting(placeStems).allSatisfy { Double($0) != nil }
        }
        let previous =
            isWhole || describesPlace
            ? nil
            : previousQuestion.flatMap { isFollowUp(lower, stemCount: own.count) ? $0 : nil }
        return NotebookQuery(
            text: trimmed, previousQuestion: previous, intent: intent,
            isAboutWholeDocuments: isWhole, language: language, describesPlace: describesPlace,
            stems: own.union(previous.map(TextTokens.informativeStems) ?? []))
    }

    // MARK: - Intent

    static func intent(of lower: String) -> NotebookQuery.Intent {
        if let navigation = navigation(lower) { return navigation }
        func matches(_ patterns: [String]) -> Bool {
            patterns.contains { lower.range(of: $0, options: .regularExpression) != nil }
        }
        if matches(comparePatterns) { return .compare }
        if matches(overviewPatterns) { return .overview }
        // "Кратко" is about the length of the answer, not about the question:
        // "кратко: какая мощность?" asks for one number.
        if !matches(factPatterns), matches(briefPatterns) { return .overview }
        if matches(enumeratePatterns) { return .enumerate }
        return .lookup
    }

    private static let comparePatterns = [
        #"\bсравни"#, #"\bсопоставь"#, #"чем\b.{0,80}\bотлича"#, #"разниц[аеу] между"#,
        #"в ч[её]м (?:же )?(?:разница|отличи)"#, #"отличи[ея] между"#, #"^отличия\b"#,
        #"\bcompare\b"#, #"\bdifferences? between\b"#, #"\bdiffer(?:s|ent)? from\b"#,
        #"\bvs\b\.?"#, #"\bversus\b"#,
    ]

    private static let overviewPatterns = [
        #"^(?:а )?(?:о|про) (?:ч[её]м|что)\b"#, #"\bо ч[её]м (?:этот|эта|это|эти|документ|текст|книг|стат|отч[её]т|файл)"#,
        #"\bпереска(?:жи|з)"#, #"\bрезюм(?:е|ируй)"#, #"\bвыжимк"#, #"\bподытож"#, #"\bобобщи"#,
        #"(?:сделай|составь|напиши|дай) (?:краткий |короткий )?(?:конспект|обзор)"#,
        #"\b(?:основн|главн|ключев)[а-я]{2,3} (?:иде|мысл|положени|вывод|тезис|тем|момент|пункт)"#,
        #"\bsummar(?:y of|i[sz]e)\b"#, #"^(?:a )?(?:short |brief )?summary\b"#, #"\btl;?dr\b"#,
        #"\b(?:main|key) (?:idea|point|takeaway|theme|topic)s?\b"#,
        #"\bgive me an overview\b"#, #"^overview\b"#,
        #"what (?:is|are) (?:this|these|the) (?:document|text|file|paper|source|report)s? about"#,
        #"^what is this (?:about|document)"#,
    ]

    private static let briefPatterns = [
        #"\b(?:кратко|коротко|вкратце)\b"#, #"\bв целом\b"#, #"\bсуть\b"#,
        #"\bсам(?:ое|ые) (?:главное|важное)\b"#, #"\bчто (?:тут |здесь )?(?:главное|важно)"#,
        #"\bbriefly\b"#, #"\bin short\b"#, #"\bgist\b"#,
    ]

    private static let factPatterns = [
        #"\b(?:как(?:ой|ая|ое|ого|ую|им|ом)|сколько|кто|когда|где|куда|почему|зачем|на сколько|насколько)\b"#,
        #"\b(?:how (?:much|many|long|old|far|often)|when|who|where|which|why)\b"#,
    ]

    private static let enumeratePatterns = [
        #"\bперечисли"#, #"\bназови (?:все|всех|вс[её])\b"#, #"(?:составь|дай|выпиши) список"#, #"^список\b"#,
        #"\bвыпиши (?:все|всех|вс[её])\b"#, #"\bкакие (?:есть|бывают|существуют)\b"#,
        #"\blist (?:all|every|the|each)\b"#, #"^list\b"#, #"\bname (?:all|every)\b"#, #"\benumerate\b"#,
        #"\bwhat are (?:all )?the\b"#,
    ]

    // MARK: - Subject

    /// What the question is about once the request itself, the words for
    /// "document" and the titles of the sources are taken away.
    static func subjectStems(_ lower: String, titles: [String] = []) -> Set<String> {
        TextTokens.informativeStems(lower)
            .subtracting(requestStems)
            .subtracting(titles.reduce(into: Set()) { $0.formUnion(TextTokens.informativeStems($1)) })
    }

    private static let requestStems = TextTokens.informativeStems(
        """
        перескажи пересказ пересказать резюме резюмируй кратко коротко краткий краткое краткая вкратце
        короткий подробно подробнее сделай составь напиши дай выжимка выжимку конспект обзор
        подытожь обобщи суть целом основные основная основное главные главная главное главный
        ключевые ключевая самое самые важное важные важно идеи идея мысли мысль положения выводы
        вывод тезисы темы тема моменты пункты содержание
        сравни сравнение сопоставь отличия отличие отличаются отличается разница между
        перечисли перечислить назови список выпиши существуют бывают
        документ документы документа документов документе текст тексты текста тексте источник
        источники источников источниках файл файлы статья статьи статье материал материалы
        книга книги книге отчёт отчёты отчет отчеты отчётах заметка заметки
        говорится сказано написано идёт идет речь рассказывается
        summary summarize summarise overview brief briefly short main key idea ideas points
        point takeaways themes topics gist give write tldr compare difference differences differ
        list enumerate name document documents text texts source sources file files paper papers
        article articles book books report reports note notes say says
        """)

    private static let placeStems = TextTokens.informativeStems(
        """
        страница странице страницы стр слайд слайде глава главе раздел разделе пункт пункте
        параграф параграфе часть находится указано изложено page slide chapter section clause
        contain contains described
        """)

    // MARK: - Navigation

    /// "страница 12", "стр. 12", "на 12 странице", "слайд 5", "page 12",
    /// "глава 3", "пункт 2.1", "chapter 3".
    static func navigation(_ lower: String) -> NotebookQuery.Intent? {
        let pagePatterns = [
            #"\b(?:страниц[аеуыи]?|стр\.?|слайд[аеу]?)\s*№?\s*(\d{1,4})\b"#,
            #"\b(\d{1,4})\s*(?:-?й|-?ой|-?ом|-?ая)?\s*(?:страниц|слайд)"#,
            #"\b(?:page|slide)\s*(\d{1,4})\b"#,
            #"\bp\.\s*(\d{1,4})\b"#,
        ]
        for pattern in pagePatterns {
            if let value = firstCapture(lower, pattern: pattern).flatMap({ Int($0) }) {
                return .navigation(page: max(0, value - 1), section: nil)
            }
        }
        let section =
            #"\b(?:глав[аеуы]|раздел[аеу]?|пункт[аеу]?|п\.|параграф[аеу]?|стать[яеюи]|§|chapter|section|clause)"#
            + #"\s*№?\s*(\d{1,3}(?:\.\d{1,3})*)(?!\d)"#
        return firstCapture(lower, pattern: section).map { .navigation(page: nil, section: $0) }
    }

    private static func firstCapture(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    // MARK: - Follow-ups

    /// Short questions that lean on the previous turn: "а почему?",
    /// "подробнее", "а собаку?", "can it be split?".
    static func isFollowUp(_ lower: String, stemCount: Int) -> Bool {
        let words = TextTokens.words(in: lower).map(String.init)
        guard !words.isEmpty, words.count <= 12 else { return false }
        if stemCount == 0 { return true }
        if let first = words.first, openers.contains(first), words.count <= 8 { return true }
        if lower.hasPrefix("what about") || lower.hasPrefix("how about") { return true }
        if stemCount == 1, words.count <= 4 { return true }
        // A pronoun points back unless the question has named something before
        // it: "сколько человек было в экспедиции и когда она началась?".
        guard words.count <= 9, let index = words.firstIndex(where: pronouns.contains) else {
            return false
        }
        return words[..<index].count { TextTokens.isInformative(Substring($0)) } <= 2
    }

    private static let openers: Set<String> = [
        "а", "и", "но", "ну", "тогда", "подробнее", "ещё", "еще", "and", "but", "so", "then", "more",
    ]

    private static let pronouns: Set<String> = [
        "он", "она", "оно", "они", "его", "её", "ее", "их", "ему", "ей", "им", "ним", "них",
        "нём", "нем", "ней", "него", "неё", "нее", "этот", "эта", "это", "эти", "этого", "этой",
        "этому", "этим", "этом", "эту", "этих", "там", "туда", "оттуда", "такой", "такая", "такие",
        "it", "its", "they", "them", "their", "this", "these", "those", "he", "she", "his",
        "him", "one", "ones",
    ]
}
