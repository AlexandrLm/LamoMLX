import Foundation

/// Writes the script of an audio overview: splits the sources into chapters
/// and asks the chat model for one question and one short answer per chapter.
/// A chapter is small enough for a 1.7B model to stay close to the text.
nonisolated struct AudioOverviewWriter: Sendable {
    /// One source with its text, in document order.
    struct Material: Sendable {
        var source: NotebookSource
        var sections: [SourceSection]
        var blocks: [SourceBlock]
    }

    struct Chapter: Equatable, Sendable {
        var sourceID: UUID
        var sourceTitle: String
        var title: String
        var text: String
    }

    /// About five to seven minutes of speech.
    static let maximumChapters = 8
    /// A chapter covers about this much text when there is room for it.
    static let chapterTokens = 350
    /// The narrator's turn stays short however much the model writes: a long
    /// monologue is hard to follow by ear.
    static let maximumSentences = 5
    /// What the model reads for one chapter at most.
    static let inputTokens = 1_800

    let engine: any InferenceEngineProtocol
    var gate: GPUWorkGate = .shared

    // MARK: - Chapters

    static func chapters(_ materials: [Material], limit: Int = maximumChapters) -> [Chapter] {
        let texts = materials.map { material in
            material.sections.map { section in
                (section: section, text: NotebookEnricher.sectionText(section, blocks: material.blocks))
            }
            .filter { !$0.text.isEmpty }
        }
        let used = Array(materials.indices.filter { !texts[$0].isEmpty }.prefix(limit))
        guard !used.isEmpty else { return [] }

        // Every source gets a chapter, longer ones get the rest.
        let tokens = texts.map { $0.reduce(0) { $0 + NotebookTokens.estimate($1.text) } }
        var counts = Dictionary(uniqueKeysWithValues: used.map { ($0, 1) })
        func load(_ index: Int) -> Int { tokens[index] / counts[index, default: 1] }
        while counts.values.reduce(0, +) < limit,
            let next = used.filter({
                load($0) > chapterTokens && counts[$0, default: 1] < texts[$0].count
            }).max(by: { load($0) < load($1) })
        {
            counts[next, default: 1] += 1
        }

        return used.flatMap { index in
            let source = materials[index].source
            return split(texts[index].map(\.text), into: counts[index, default: 1]).map { range in
                let part = texts[index][range]
                let share = max(80, inputTokens / part.count)
                let text = part.map { entry in
                    let body = shorten(entry.text, summary: entry.section.summary, tokens: share)
                    return entry.section.title.isEmpty ? body : "\(entry.section.title)\n\(body)"
                }
                return Chapter(
                    sourceID: source.id, sourceTitle: source.title,
                    title: part.first?.section.title ?? source.title,
                    text: NotebookEnricher.truncate(
                        text.joined(separator: "\n\n"), tokens: inputTokens))
            }
        }
    }

    /// Consecutive groups of about the same length, none of them empty.
    static func split(_ texts: [String], into count: Int) -> [Range<Int>] {
        guard !texts.isEmpty else { return [] }
        let count = min(max(count, 1), texts.count)
        let sizes = texts.map { max(1, NotebookTokens.estimate($0)) }
        var remaining = sizes.reduce(0, +)
        var ranges: [Range<Int>] = []
        var start = 0
        for group in 0..<count {
            let groupsLeft = count - group
            let target = remaining / groupsLeft
            var end = start + 1
            var size = sizes[start]
            // Leave at least one text for each of the following groups.
            while end < texts.count - (groupsLeft - 1), size + sizes[end] / 2 <= target {
                size += sizes[end]
                end += 1
            }
            if groupsLeft == 1 { end = texts.count }
            remaining -= sizes[start..<end].reduce(0, +)
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }

    /// A ready summary says more about a long section than its first lines.
    private static func shorten(_ text: String, summary: String?, tokens: Int) -> String {
        guard NotebookTokens.estimate(text) > tokens else { return text }
        return NotebookEnricher.truncate(summary ?? text, tokens: tokens)
    }

    // MARK: - Script

    /// The language most of the text is written in.
    static func language(of materials: [Material]) -> String {
        var weights: [String: Int] = [:]
        for material in materials {
            guard let language = material.source.language else { continue }
            weights[language, default: 0] += max(1, material.source.tokenCount)
        }
        return weights.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? "en"
    }

    /// `progress` receives the number of finished chapters.
    func script(
        title: String, chapters: [Chapter], language: String,
        progress: @Sendable (Int) async -> Void
    ) async throws -> [AudioOverview.Line] {
        var lines: [AudioOverview.Line] = []
        func say(_ speaker: AudioOverview.Speaker, _ text: String) {
            guard !text.isEmpty else { return }
            lines.append(.init(id: lines.count, speaker: speaker, text: text))
        }

        let phrases = AudioOverviewPhrases(language: language)
        let severalSources = Set(chapters.map(\.sourceID)).count > 1
        say(.host, phrases.opening(title))
        var spoken = 0
        for (index, chapter) in chapters.enumerated() {
            let output = try await complete(
                UtilityRequest(
                    prompt: Self.prompt(chapter, language: language), maxTokens: 360,
                    contextTokens: 4_096))
            let reply = Self.parse(output, material: chapter.text)
            if !reply.answer.isEmpty {
                if severalSources, index == 0 || chapters[index - 1].sourceID != chapter.sourceID {
                    say(.host, phrases.source(chapter.sourceTitle))
                }
                say(.host, reply.question)
                say(.narrator, reply.answer)
                spoken += 1
            }
            await progress(index + 1)
        }
        guard spoken > 0 else { throw AudioOverviewError.emptyScript }
        say(.host, phrases.closing)
        return lines
    }

    /// A question from the user takes the model away; the chapter is written
    /// again after it, and after the app returns from the background.
    private func complete(_ request: UtilityRequest) async throws -> String {
        while true {
            do {
                return try await gate.performWhenActive { try await engine.complete(request) }
            } catch is CancellationError {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    static func prompt(_ chapter: Chapter, language: String) -> String {
        let name = NotebookPromptBuilder.languageName(language) ?? "the language of the passage"
        return """
            You write one part of a spoken audio overview for a listener who has not read the \
            document. Write in \(name).
            Use only facts from the passage below. Copy names, numbers and dates exactly. Do not \
            mention the passage or these instructions.
            Reply in exactly this format and nothing else:
            QUESTION: <one short question a curious listener would ask and the passage answers>
            ANSWER: <3–5 plain conversational sentences with the most important and interesting \
            facts, no lists, headings or markup>

            Document: \(chapter.sourceTitle)
            Section: \(chapter.title)

            \(ToolDataBoundary.wrap(ToolDataBoundary.neutralizeTemplateTokens(chapter.text), token: "PASSAGE"))
            """
    }

    struct Reply: Equatable, Sendable {
        var question: String
        var answer: String
    }

    /// Small models drift from the format: without the labels the whole reply
    /// is the answer. Sentences with numbers the passage does not have are
    /// dropped, because a listener cannot check them.
    static func parse(_ output: String, material: String) -> Reply {
        var question = ""
        var answer: [String] = []
        var inQuestion = false
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let rest = strip(["QUESTION", "ВОПРОС"], from: line) {
                inQuestion = true
                question = rest
            } else if let rest = strip(["ANSWER", "ОТВЕТ"], from: line) {
                inQuestion = false
                answer.append(rest)
            } else if inQuestion, question.isEmpty {
                question = line
            } else if !line.isEmpty {
                inQuestion = false
                answer.append(line)
            }
        }
        let known = numbers(in: material)
        // Stress marks the model puts over vowels break the pronunciation.
        let plain = CitationParser.strippingMarkers(answer.joined(separator: "\n"))
            .replacingOccurrences(of: "\u{0301}", with: "")
        var all = CitationVerifier.split(plain)
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        // The token limit cuts the last sentence in the middle.
        if all.count > 1, let last = all.last?.last, !".!?…»\")".contains(last) {
            all.removeLast()
        }
        // Qwen sometimes slips into Chinese in the middle of a sentence.
        let expectsHan = containsHan(material)
        let sentences = all
            .filter { numbers(in: $0).isSubset(of: known) && (expectsHan || !containsHan($0)) }
            .prefix(maximumSentences)
        let spokenQuestion = VoiceSpeechText.clean(CitationParser.strippingMarkers(question))
        return Reply(
            question: numbers(in: spokenQuestion).isSubset(of: known) ? spokenQuestion : "",
            answer: VoiceSpeechText.clean(sentences.joined(separator: " ")))
    }

    private static func containsHan(_ text: String) -> Bool {
        text.range(of: #"\p{Han}"#, options: .regularExpression) != nil
    }

    private static func strip(_ labels: [String], from line: String) -> String? {
        let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: "*# "))
        for label in labels where bare.uppercased().hasPrefix(label) {
            let rest = bare.dropFirst(label.count).drop { $0 == "*" || $0 == " " }
            guard rest.first == ":" else { continue }
            return rest.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: "* "))
        }
        return nil
    }

    /// "12 500", "12,5" and "12.5" compare equal to the same number written
    /// another way.
    static func numbers(in text: String) -> Set<String> {
        let joined = text.replacingOccurrences(
            of: #"(?<=(?<!\d)\d{1,3})[ \u00A0\u202F](?=\d{3}(?!\d))"#, with: "",
            options: .regularExpression)
        var result: Set<String> = []
        var start = joined.startIndex
        while let range = joined.range(
            of: #"\d+(?:[.,]\d+)*"#, options: .regularExpression, range: start..<joined.endIndex)
        {
            result.insert(joined[range].replacingOccurrences(of: ",", with: "."))
            start = range.upperBound
        }
        return result
    }
}

nonisolated enum AudioOverviewError: LocalizedError, Equatable {
    case noText
    case emptyScript
    case voiceUnavailable
    case downloadDeclined
    case callActive
    case modelNotReady(String?)

    var errorDescription: String? {
        switch self {
        case .noText:
            String(localized: "В выбранных источниках нет текста, о котором можно рассказать.")
        case .emptyScript:
            String(localized: "Модель не смогла написать сценарий. Попробуйте ещё раз или выберите другую модель.")
        case .voiceUnavailable:
            String(localized: "Голос не загрузился. Проверьте сеть и свободное место.")
        case .downloadDeclined:
            String(localized: "Без голосовой модели аудиообзор не записать.")
        case .callActive:
            String(localized: "Сначала завершите звонок.")
        case .modelNotReady(let message):
            message ?? String(localized: "Модель не загружена.")
        }
    }
}

/// What the host says around the chapters. It is part of the recording, so it
/// follows the language of the sources, not of the interface; languages
/// without a translation get only the titles.
nonisolated struct AudioOverviewPhrases: Sendable {
    let language: String

    func opening(_ title: String) -> String {
        switch language {
        case "ru": "\(title). Коротко о главном."
        case "en": "\(title). The main points, in brief."
        default: "\(title)."
        }
    }

    func source(_ title: String) -> String {
        switch language {
        case "ru": "Источник: \(title)."
        case "en": "From the source: \(title)."
        default: "\(title)."
        }
    }

    var closing: String {
        switch language {
        case "ru": "На этом всё. Подробности — в самих источниках."
        case "en": "That is all. The details are in the sources themselves."
        default: ""
        }
    }
}
