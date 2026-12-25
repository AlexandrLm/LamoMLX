import Foundation

/// How long to wait after a pause before answering. A finished question gets
/// a quick answer; "расскажи мне про…" gets time to end.
nonisolated enum VoiceEndpoint {
    /// How patient the call is, chosen in settings.
    enum Patience: String, CaseIterable, Identifiable, Sendable {
        case quick, normal, patient

        var id: String { rawValue }

        var factor: Double {
            switch self {
            case .quick: 0.8
            case .normal: 1
            case .patient: 1.7
            }
        }
    }

    static func silence(after text: String, patience: Patience = .normal) -> Double {
        base(for: text) * patience.factor
    }

    /// The phrase breaks off: a preposition, a conjunction or a comma is last.
    static func isUnfinished(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return false }
        if ",:;-–—…".contains(last) || trimmed.hasSuffix("...") { return true }
        // Recognition closes any phrase with a period, but asks on purpose.
        guard last != "?", last != "!" else { return false }
        return hangingWords.contains(lastWord(of: trimmed))
    }

    private static func base(for text: String) -> Double {
        if text.isEmpty { return 0.6 }
        if isUnfinished(text) { return 1.7 }
        switch text.last {
        case "?", "!", "？", "！": return 0.6
        case ".", "。": return 0.75
        // Recognition often leaves the question mark out.
        default: return isWholeQuestion(text) ? 0.6 : 0.85
        }
    }

    private static func isWholeQuestion(_ text: String) -> Bool {
        let words = words(of: text)
        return words.count >= 3 && words.prefix(2).contains(where: questionWords.contains)
    }

    private static func words(of text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    static func lastWord(of text: String) -> String {
        words(of: text).last ?? ""
    }

    private static let questionWords: Set<String> = [
        "сколько", "какой", "какая", "какое", "какие", "кто", "что", "где", "куда", "откуда",
        "когда", "почему", "зачем", "как", "чем", "чей", "who", "what", "where", "when", "why",
        "how", "which", "whose",
    ]

    /// Words that ask for one more word, in the languages of the interface.
    private static let hangingWords: Set<String> = [
        // Russian
        "и", "а", "но", "или", "либо", "что", "чтобы", "если", "когда", "потому", "поэтому",
        "как", "какой", "какая", "какие", "который", "которая", "которые", "где", "чем", "про",
        "о", "об", "обо", "в", "во", "на", "с", "со", "к", "ко", "по", "за", "для", "от", "до",
        "из", "у", "под", "над", "при", "без", "между", "через", "около", "не", "ну", "э", "ээ",
        "эээ", "эм", "м", "мм", "это", "мой", "моя", "мои", "самый", "самая", "самые", "очень",
        "например", "есть", "также", "типа", "короче", "значит",
        // English
        "and", "or", "but", "because", "so", "if", "when", "the", "a", "an", "to", "of", "for",
        "with", "about", "in", "on", "at", "from", "by", "my", "your", "is", "are", "um", "uh",
        "like", "that", "which", "very",
    ]
}

/// The phrase as the caller said it, put together from the parts between pauses.
nonisolated enum VoiceTranscript {
    static func join(_ parts: [String]) -> String {
        parts.reduce(into: "") { result, part in
            let next = tidy(part)
            guard !next.isEmpty else { return }
            guard !result.isEmpty else {
                result = next
                return
            }
            // A pause inside a phrase is recognized as its end.
            let goesOn =
                next.first?.isLowercase == true
                || (result.hasSuffix(".") && VoiceEndpoint.isUnfinished(result))
            if goesOn, result.hasSuffix("."), !result.hasSuffix("..") { result.removeLast() }
            result += " " + next
        }
    }
}

nonisolated extension VoiceTranscript {
    /// Recognition may leave a space before a mark: "Подожди . Лучше".
    static func tidy(_ text: String) -> String {
        text.replacing(/\s+([.,!?;:…])/) { String($0.1) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What the caller meant by speaking over the answer.
nonisolated enum VoiceInterruption: Equatable {
    /// "Угу": the answer goes on.
    case nod
    /// "Стоп": the answer ends and nothing else is asked.
    case stop
    case question

    static func classify(_ text: String) -> VoiceInterruption {
        let words = text.lowercased()
            .split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard !words.isEmpty else { return .nod }
        if words.count <= 3, words.allSatisfy(nods.contains) { return .nod }
        if words.count <= 3, words.contains(where: stops.contains),
            words.allSatisfy({ stops.contains($0) || nods.contains($0) || fillers.contains($0) })
        {
            return .stop
        }
        return .question
    }

    private static let nods: Set<String> = [
        "угу", "ага", "мгм", "мм", "ммм", "хм", "да", "так", "ясно", "понятно", "понял",
        "поняла", "окей", "ок", "хорошо", "ладно", "ух", "ого", "а",
        "uh", "huh", "mhm", "mm", "hmm", "yeah", "yes", "ok", "okay", "right", "sure", "wow",
    ]
    private static let stops: Set<String> = [
        "стоп", "хватит", "замолчи", "тихо", "достаточно", "остановись", "помолчи", "тише",
        "stop", "enough", "quiet",
    ]
    private static let fillers: Set<String> = [
        "всё", "все", "спасибо", "пожалуйста", "ну", "please", "thanks", "that's", "it's",
    ]
}
